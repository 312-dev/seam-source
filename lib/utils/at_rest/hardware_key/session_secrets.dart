// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/cipher.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/encryption/ssss.dart' show cacheTypes;
import 'package:matrix/matrix.dart';
import 'package:webcrypto/webcrypto.dart';

/// The secure storage the Matrix SDK keeps its own copy of each account's
/// session in (`MatrixSdkDatabase.secureStorage`): `client_data_<name>`
/// (homeserver, access and refresh token, user and device id),
/// `olm_account_<name>` (the pickled Olm account) and
/// `ssss_cache_<name>_<type>` (the cached cross-signing and key backup
/// secrets). The SDK reads it first whenever it loads the account, so a
/// database that lost its session comes back signed in from it.
typedef SecretStorage = ({
  Future<String?> Function(String key) read,
  Future<void> Function(String key, String value) write,
  Future<void> Function(String key) delete,
});

/// The platform's secure storage as a [SecretStorage].
SecretStorage platformSecretStorage() {
  const storage = FlutterSecureStorage(iOptions: iosOptions);
  return (
    read: (key) => storage.read(key: key),
    write: (key, value) => storage.write(key: key, value: value),
    delete: (key) => storage.delete(key: key),
  );
}

/// What the database builder hands the SDK as its secure storage: [base]
/// itself, or, while a hardware key holds the data
/// ([HardwareKey.sessionKey]), [base] with every value sealed
/// ([SealedSecretStorage]). Without the DEK nothing in it can be read.
SecretStorage databaseSecretStorage(SecretStorage base) {
  final key = HardwareKey.instance?.sessionKey;
  return key == null ? base : SealedSecretStorage(base, key).storage;
}

/// The SDK's secure-storage keys of the account [clientName].
List<String> sessionSecretKeysOf(String clientName) => [
  'client_data_$clientName',
  'olm_account_$clientName',
  for (final type in cacheTypes) 'ssss_cache_${clientName}_$type',
];

/// Moves the SDK's copies of the sessions of [clientNames] in [base] under
/// [key]: each plain value is sealed, and deleted once the sealed one
/// reads back. Safe to run again after a crash.
Future<void> sealSessionSecrets(
  SecretStorage base,
  Uint8List key,
  Iterable<String> clientNames,
) async {
  final sealed = SealedSecretStorage(base, key);
  for (final name in clientNames) {
    for (final entry in sessionSecretKeysOf(name)) {
      final plain = await base.read(entry);
      if (plain != null) await sealed.move(entry, plain);
    }
  }
}

/// Deletes the SDK's copies of the sessions of [clientNames], plain and
/// sealed, so a new database starts signed out.
Future<void> deleteSessionSecrets(
  SecretStorage base,
  Iterable<String> clientNames,
) async {
  for (final name in clientNames) {
    for (final entry in sessionSecretKeysOf(name)) {
      await base.delete(entry);
      await base.delete(SealedSecretStorage.sealedKey(entry));
    }
  }
}

/// [base] with each value sealed under [key] with AES-256-GCM (BoringSSL
/// through webcrypto), the storage key as additional data, so a value
/// opens only under its own name. A sealed value is kept under
/// [sealedKey] of its name, `v1:` and base64 of the 12-byte nonce and the
/// ciphertext with its tag.
///
/// A plain value left under the name itself (written before the hardware
/// key) is read once, sealed, and deleted once the sealed copy reads back.
/// A sealed value that does not open (another DEK's) reads as missing.
class SealedSecretStorage {
  final SecretStorage base;
  final Uint8List key;

  SealedSecretStorage(this.base, this.key);

  static const _prefix = 'dev.seam.sealed.';
  static const _version = 'v1:';

  static String sealedKey(String name) => '$_prefix$name';

  late final Future<AesGcmSecretKey> _aes = AesGcmSecretKey.importRawKey(key);
  final _random = Random.secure();

  SecretStorage get storage => (read: read, write: write, delete: delete);

  Future<String> _seal(String name, String value) async {
    final iv = Uint8List.fromList(
      List.generate(12, (_) => _random.nextInt(256)),
    );
    final sealed = await (await _aes).encryptBytes(
      utf8.encode(value),
      iv,
      additionalData: utf8.encode(name),
    );
    return '$_version${base64Encode([...iv, ...sealed])}';
  }

  Future<String?> _open(String name, String sealed) async {
    if (!sealed.startsWith(_version)) return null;
    try {
      final bytes = base64Decode(sealed.substring(_version.length));
      final plain = await (await _aes).decryptBytes(
        bytes.sublist(12),
        bytes.sublist(0, 12),
        additionalData: utf8.encode(name),
      );
      return utf8.decode(plain);
    } catch (e) {
      Logs().w('Session secret $name does not open under this key');
      return null;
    }
  }

  Future<String?> read(String name) async {
    final sealed = await base.read(sealedKey(name));
    if (sealed != null) return _open(name, sealed);
    final plain = await base.read(name);
    if (plain != null) await move(name, plain);
    return plain;
  }

  Future<void> write(String name, String value) async {
    await base.write(sealedKey(name), await _seal(name, value));
    await base.delete(name);
  }

  Future<void> delete(String name) async {
    await base.delete(sealedKey(name));
    await base.delete(name);
  }

  /// Seals [plain], the value under [name], and deletes the plain copy once
  /// the sealed one reads back as the same value.
  Future<void> move(String name, String plain) async {
    await base.write(sealedKey(name), await _seal(name, plain));
    final back = await base.read(sealedKey(name));
    if (back == null || await _open(name, back) != plain) {
      Logs().w('Session secret $name did not read back; keeping it plain');
      return;
    }
    await base.delete(name);
  }
}
