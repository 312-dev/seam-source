// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/key_hierarchy.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/session_secrets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the self-hosting secrets live: the device's Ed25519 seed (its
/// identity to the server it claimed) and each export's age identity.
///
/// - iOS and macOS: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`
///   (`first_unlock_this_device`), so the items stay out of backups and
///   never restore onto another device; not synced to iCloud Keychain; and
///   with no access group, so they land in the app's default one (its app
///   ID), not the app group its extensions share (they never need these).
///   macOS uses the data protection keychain, where that class applies.
/// - Android: `resetOnError: false`. The plugin's default answers a
///   Keystore error by deleting everything it stores, which would orphan
///   the server's pairing; here the error surfaces instead
///   ([SecureStoreUnavailable]).
const selfhostSecureStorage = FlutterSecureStorage(
  iOptions: IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
  mOptions: MacOsOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  ),
  aOptions: AndroidOptions(resetOnError: false),
);

/// Why [SecureStoreUnavailable] was thrown.
enum SecureStoreFailure {
  /// Any other platform error (an Android Keystore error, a locked
  /// keychain).
  platformError,

  /// Linux: the keyring is locked and was not unlocked.
  keyringLocked,

  /// Linux: no Secret Service (gnome-keyring, KWallet, KeePassXC) is
  /// running, so libsecret has nowhere to keep secrets. Nothing falls back
  /// to a plain file.
  noSecretService,

  /// Windows: the hardware key holds these secrets but is not unwrapped yet
  /// (`HardwareKeyGate` has not run, or its prompt was closed).
  hardwareKeyLocked,

  /// Windows: a sealed secret is there but does not open under this
  /// hardware key (the TPM was cleared, or the data came from another
  /// machine). It is kept, and never read as missing.
  sealedUnderAnotherKey,
}

/// The secure storage could not be read or written. The stored secret is
/// not known to be gone: the app shows an error with a retry and never
/// makes a new key in its place, which would leave the server paired to a
/// key nobody holds. Carries the platform's error code only; its message
/// can name internals.
class SecureStoreUnavailable implements Exception {
  final String store;
  final String code;
  final SecureStoreFailure reason;

  const SecureStoreUnavailable(
    this.store,
    this.code, [
    this.reason = SecureStoreFailure.platformError,
  ]);

  @override
  String toString() =>
      'SecureStoreUnavailable($store: ${switch (reason) {
        SecureStoreFailure.noSecretService => 'no Secret Service is running (start gnome-keyring, KWallet or '
            'KeePassXC); nothing is stored in a plain file',
        SecureStoreFailure.keyringLocked => 'the keyring is locked',
        SecureStoreFailure.hardwareKeyLocked => 'the hardware key is locked',
        SecureStoreFailure.sealedUnderAnotherKey => 'sealed under another hardware key',
        SecureStoreFailure.platformError => code,
      }})';
}

/// Runs one storage call, turning a platform error into
/// [SecureStoreUnavailable].
Future<T> guardSecureStore<T>(String store, Future<T> Function() call) async {
  try {
    return await call();
  } on PlatformException catch (e) {
    throw SecureStoreUnavailable(store, e.code, _reasonOf(e));
  }
}

/// flutter_secure_storage_linux answers `KeyringLocked`, or
/// `Libsecret error` with libsecret's message, which names
/// `org.freedesktop.secrets` when no Secret Service provides it.
SecureStoreFailure _reasonOf(PlatformException e) {
  if (e.code == 'KeyringLocked') return SecureStoreFailure.keyringLocked;
  final m = (e.message ?? '').toLowerCase();
  if (e.code == 'Libsecret error' &&
      (m.contains('org.freedesktop.secrets') || m.contains('secret service'))) {
    return SecureStoreFailure.noSecretService;
  }
  return SecureStoreFailure.platformError;
}

/// What the app's hardware key offers the self-hosting secrets: whether
/// the device has a chip the hardware key uses, and its selfhost key while
/// unwrapped ([HardwareKey.selfhostKey]).
typedef HardwareKeyAccess = ({bool chip, Uint8List? key});

HardwareKeyAccess appHardwareKey() {
  final hk = HardwareKey.instance;
  if (hk == null) return (chip: false, key: null);
  return (chip: hk.active || hk.capability.available, key: hk.selfhostKey);
}

/// How the self-hosting secrets are protected on this device, for the
/// screens to say so.
enum SelfhostProtection {
  /// iOS, macOS: the keychain, this device only. Android: the Keystore.
  platformKeychain,

  /// Windows with a TPM: sealed under the app's hardware key.
  hardwareKey,

  /// Windows without a chip: the plugin's DPAPI file, readable by any
  /// process of the same Windows user.
  userScope,

  /// Linux: libsecret (a Secret Service), or an error when there is none.
  secretService,
}

/// The storage behind [SecureDeviceKeyStore] and [SecureExportKeyStore].
abstract interface class SelfhostSecretStorage {
  Future<String?> read(String store, String key);
  Future<void> write(String store, String key, String value);
  Future<void> delete(String store, String key);
}

/// [selfhostSecureStorage] on every platform, and on Windows with a
/// hardware key each value sealed under its selfhost key
/// ([KeyHierarchy.selfhostKey]) with [SealedSecretStorage], as the SDK's
/// session copies are: AES-256-GCM, the storage key as additional data,
/// kept under `dev.seam.sealed.<key>`. The DPAPI file then holds only
/// ciphertext that opens with the TPM-wrapped key.
///
/// On Windows without a chip (a VM, a TPM turned off) values go to the
/// DPAPI file as the plugin keeps them, as the databases keep their
/// secure-storage password there ([protection] says
/// [SelfhostProtection.userScope]). On Linux libsecret is the only store:
/// with no Secret Service every call fails
/// ([SecureStoreFailure.noSecretService]).
class PlatformSelfhostStorage implements SelfhostSecretStorage {
  final FlutterSecureStorage plugin;
  final HardwareKeyAccess Function() hardwareKey;

  const PlatformSelfhostStorage({
    this.plugin = selfhostSecureStorage,
    this.hardwareKey = appHardwareKey,
  });

  bool get _windows => defaultTargetPlatform == TargetPlatform.windows;

  SelfhostProtection get protection => switch (defaultTargetPlatform) {
    TargetPlatform.windows =>
      hardwareKey().chip
          ? SelfhostProtection.hardwareKey
          : SelfhostProtection.userScope,
    TargetPlatform.linux => SelfhostProtection.secretService,
    _ => SelfhostProtection.platformKeychain,
  };

  SecretStorage get _base => (
    read: (k) => plugin.read(key: k),
    write: (k, v) => plugin.write(key: k, value: v),
    delete: (k) => plugin.delete(key: k),
  );

  /// The sealing layer while it applies, or null for the plain plugin.
  SealedSecretStorage? _sealed(String store) {
    if (!_windows) return null;
    final hk = hardwareKey();
    if (!hk.chip) return null;
    final key = hk.key;
    if (key == null) {
      throw SecureStoreUnavailable(
        store,
        'hardware_key_locked',
        SecureStoreFailure.hardwareKeyLocked,
      );
    }
    return SealedSecretStorage(_base, key);
  }

  @override
  Future<String?> read(String store, String key) => guardSecureStore(
    store,
    () async {
      final sealed = _sealed(store);
      if (sealed == null) return plugin.read(key: key);
      if (await plugin.read(key: SealedSecretStorage.sealedKey(key)) != null) {
        final value = await sealed.read(key);
        if (value == null) {
          throw SecureStoreUnavailable(
            store,
            'sealed_under_another_key',
            SecureStoreFailure.sealedUnderAnotherKey,
          );
        }
        return value;
      }
      // Nothing sealed: a plain value from before is sealed now.
      return sealed.read(key);
    },
  );

  @override
  Future<void> write(String store, String key, String value) =>
      guardSecureStore(store, () async {
        final sealed = _sealed(store);
        if (sealed == null) return plugin.write(key: key, value: value);
        return sealed.write(key, value);
      });

  @override
  Future<void> delete(String store, String key) =>
      guardSecureStore(store, () async {
        await plugin.delete(key: SealedSecretStorage.sealedKey(key));
        await plugin.delete(key: key);
      });
}
