// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:math';
import 'dart:typed_data';

import 'package:fluffychat/utils/at_rest/at_rest_key.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_channel.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_state.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/key_hierarchy.dart';
import 'package:matrix/matrix.dart';

/// One database file the DEK's key protects: an account's SDK database, or
/// its message search index ([disposable], as it is rebuilt from the SDK
/// database).
class HardwareKeyDatabase {
  final String path;
  final bool disposable;

  const HardwareKeyDatabase(this.path, {this.disposable = false});

  @override
  String toString() => 'HardwareKeyDatabase($path)';
}

/// What the migration needs to do to the database files.
abstract interface class DatabaseRekeyer {
  /// Every database file that may exist, whether it does or not.
  Future<List<HardwareKeyDatabase>> databases();

  /// Moves [database] to the passphrase [to]: nothing to do when the file
  /// is missing, already opens with [to], or is plain SQLite (the database
  /// builder encrypts that as it opens it). Otherwise it must open with
  /// [from] and is rekeyed, then checked to open with [to]. Throws when it
  /// opens with neither.
  Future<void> rekey(
    HardwareKeyDatabase database, {
    String? from,
    required String to,
  });

  /// Whether [database] is missing, plain, or opens with [passphrase].
  Future<bool> opensWith(HardwareKeyDatabase database, String? passphrase);

  /// Deletes [database] and its journal files.
  Future<void> delete(HardwareKeyDatabase database);
}

/// The database password of the secure-storage scheme
/// (`cipher.dart`), which the hardware key replaces.
abstract interface class DatabasePasswordStore {
  /// The stored password, or null. Never creates one.
  Future<String?> read();
  Future<void> delete();
}

/// How [HardwareKey.open] ended.
enum HardwareKeyOpen {
  /// No chip on this device, or this platform does not use one: the
  /// databases keep the secure-storage password ([HardwareKey.capability]
  /// says why).
  password,

  /// The DEK is unwrapped (or was made and wrapped just now) and every
  /// database opens with its key.
  unlocked,

  /// The presence prompt was closed. Ask again.
  cancelled,

  /// The chip failed for a reason that may pass. Ask again; nothing was
  /// deleted.
  failed,

  /// The KEK or the wrapped DEK was gone for good. Local data was wiped, a
  /// new hardware key was set up where the device still has a chip
  /// (`HardwareKey.active`), and the app starts signed out: message history
  /// comes back through key backup.
  lostAndReset,
}

/// Mechanics for a choice Grayson has not made yet: what the app tells the
/// person when the device has no chip and the databases stay on the
/// secure-storage password. Nothing reads [policy] for UI yet.
enum HardwareKeyFallbackPolicy { silent, warn }

/// The at-rest key wrapped by a key in the Secure Enclave or the TPM.
///
/// The DEK ([KeyHierarchy]) lives wrapped on disk ([HardwareKeyState]) and
/// unwrapped only in this object. [open] runs once before any database
/// opens: it sets the hardware key up on the first start with a chip,
/// moving every database from the secure-storage password to the DEK's key
/// (crash-safe, see [HardwareKeyState.rekeying]), and on later starts
/// unwraps the DEK, asking for presence where the KEK needs it.
///
/// The protection is at rest: Seam not running, the machine off, disk
/// images, backups, other users. While Seam runs, locked or not, the DEK
/// and the keys derived from it stay in this process, as sync, media
/// fetches and notifications need them; they go when the process does.
/// The open databases keep their SQLCipher key inside SQLCipher, and
/// [databasePassphrase] is a Dart string, which cannot be wiped.
class HardwareKey implements AtRestKeySource {
  final HardwareKeyChannel channel;
  final HardwareKeyStateStore store;
  final DatabaseRekeyer rekeyer;
  final DatabasePasswordStore passwords;

  /// Deletes every account's local data (databases and the SDK's copy of
  /// each session in secure storage), so the app starts signed out. Called
  /// when the DEK is lost.
  final Future<void> Function() wipeLocalData;

  /// Moves the SDK's copy of each session in secure storage under the
  /// session key ([KeyHierarchy.sessionKey]), during the migration
  /// (`sealSessionSecrets`).
  final Future<void> Function(Uint8List sessionKey)? sealSessionSecrets;
  final Random _random;

  HardwareKey({
    required this.channel,
    required this.store,
    required this.rekeyer,
    required this.passwords,
    required this.wipeLocalData,
    this.sealSessionSecrets,
    Random? random,
  }) : _random = random ?? Random.secure();

  /// The one the app uses, on the platforms that use one
  /// (`hardware_key_setup.dart`). Null elsewhere.
  static HardwareKey? instance;

  static HardwareKeyFallbackPolicy? fallbackPolicy;

  HardwareKeyCapability capability = HardwareKeyCapability.none;
  HardwareKeyState? _state;
  Uint8List? _dek;
  Uint8List? _mediaKey;
  Uint8List? _sessionKey;
  Uint8List? _selfhostKey;
  String? _databasePassphrase;

  /// Whether the databases are under the DEK's key (after [open] answered
  /// [HardwareKeyOpen.unlocked], or [HardwareKeyOpen.lostAndReset] on a
  /// device that still has a chip).
  bool get active => _databasePassphrase != null;

  /// Whether the KEK asks for presence. Unknown (false) before [readState].
  bool get presence => _state?.presence ?? false;

  /// The key of the SDK's copy of each session in secure storage while
  /// [active] (`session_secrets.dart`).
  Uint8List? get sessionKey => active ? _sessionKey : null;

  /// The key of the self-hosting secrets while [active]
  /// (`lib/utils/selfhost/secure_store.dart`).
  Uint8List? get selfhostKey => active ? _selfhostKey : null;

  /// The SQLCipher passphrase while [active].
  String? get databasePassphrase => _databasePassphrase;

  /// Whether the device would fall back to the secure-storage password and
  /// [fallbackPolicy] asks for a warning.
  bool get shouldWarnAboutFallback =>
      !active &&
      !capability.available &&
      fallbackPolicy == HardwareKeyFallbackPolicy.warn;

  /// Reads the stored state and what the device offers, without prompting.
  /// Answers whether [open] will need the user's presence.
  Future<bool> readState() async {
    _state = await store.read();
    capability = await channel.capability();
    return _state?.presence ?? false;
  }

  /// Sets up, unwraps or recovers the DEK before any database opens.
  /// [presence] is whether a new KEK asks for presence (the app lock's
  /// setting); [reason] is shown in the prompt. Where the chip does not ask
  /// for presence itself ([HardwareKeyCapability.presenceInHardware]), the
  /// caller has asked the device lock already.
  Future<HardwareKeyOpen> open({
    required bool presence,
    required String reason,
  }) async {
    final state = _state ?? await store.read();
    _state = state;
    if (state == null) return _setUp(presence: presence);

    final result = await channel.unwrap(state.tag, state.wrapped, reason);
    switch (result.outcome) {
      case UnwrapOutcome.cancelled:
        return HardwareKeyOpen.cancelled;
      case UnwrapOutcome.failed:
        return HardwareKeyOpen.failed;
      case UnwrapOutcome.keyMissing:
      case UnwrapOutcome.badData:
        return _recoverLost(state, presence: presence);
      case UnwrapOutcome.unwrapped:
        _take(result.key!);
        if (!state.rekeying) {
          _databasePassphrase = KeyHierarchy.databasePassphrase(_dek!);
          return HardwareKeyOpen.unlocked;
        }
        return _finishMigration(state, await passwords.read());
    }
  }

  Future<HardwareKeyOpen> _setUp({required bool presence}) async {
    if (!capability.available) capability = await channel.capability();
    if (!capability.available) {
      Logs().i('Hardware key: no key chip, keeping the database password');
      return HardwareKeyOpen.password;
    }
    final old = await passwords.read();
    final dek = KeyHierarchy.newDek(_random);
    final HardwareKeyState state;
    try {
      state = await _wrapNew(dek, presence: presence);
    } catch (e, s) {
      Logs().w('Hardware key: unable to set up, keeping the password', e, s);
      return HardwareKeyOpen.password;
    }
    // The marker goes down with the wrapped DEK, before any database
    // changes, so a crash from here on resumes the migration.
    await store.write(state);
    _state = state;
    _take(dek);
    Logs().i('Hardware key: set up in the ${state.kind.name}');
    return _finishMigration(state, old);
  }

  Future<HardwareKeyState> _wrapNew(
    Uint8List dek, {
    required bool presence,
  }) async {
    final tag = _newTag();
    await channel.createKey(tag, presence: presence);
    final wrapped = await channel.wrap(tag, dek);
    return HardwareKeyState(
      tag: tag,
      kind: capability.kind!,
      presence: presence,
      wrapped: wrapped,
      rekeying: true,
    );
  }

  String _newTag() {
    final bytes = List.generate(8, (_) => _random.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'dev.seam.at-rest.kek.$hex';
  }

  /// Moves every database to the DEK's key and the SDK's session copies
  /// under the session key, then clears the marker and deletes the old
  /// password. A database that cannot be moved puts every
  /// one back on [old] and drops the hardware key, so the app starts on the
  /// password as before and tries again next start.
  Future<HardwareKeyOpen> _finishMigration(
    HardwareKeyState state,
    String? old,
  ) async {
    final passphrase = KeyHierarchy.databasePassphrase(_dek!);
    final databases = await rekeyer.databases();
    final moved = <HardwareKeyDatabase>[];
    for (final database in databases) {
      try {
        await rekeyer.rekey(database, from: old, to: passphrase);
        moved.add(database);
      } catch (e, s) {
        if (database.disposable) {
          Logs().w('Hardware key: dropping ${database.path}', e, s);
          await rekeyer.delete(database);
          continue;
        }
        Logs().e('Hardware key: unable to rekey ${database.path}', e, s);
        // With no old password there is nothing to go back to, and a file
        // that opens with neither key was unreadable before: the database
        // builder replaces it as it would have.
        if (old == null) continue;
        return _rollBack(state, moved, old, passphrase);
      }
    }
    // The plain copy of each one goes only once its sealed copy reads back,
    // and the marker stays until then, so a crash here seals again.
    try {
      await sealSessionSecrets?.call(_sessionKey!);
    } catch (e, s) {
      Logs().w('Hardware key: unable to seal the session secrets', e, s);
    }
    await store.write(state.copyWith(rekeying: false));
    _state = state.copyWith(rekeying: false);
    await passwords.delete();
    _databasePassphrase = passphrase;
    Logs().i('Hardware key: ${databases.length} database files on the DEK');
    return HardwareKeyOpen.unlocked;
  }

  Future<HardwareKeyOpen> _rollBack(
    HardwareKeyState state,
    List<HardwareKeyDatabase> moved,
    String old,
    String passphrase,
  ) async {
    for (final database in moved) {
      try {
        await rekeyer.rekey(database, from: passphrase, to: old);
      } catch (e, s) {
        Logs().e('Hardware key: unable to roll back ${database.path}', e, s);
        await rekeyer.delete(database);
      }
    }
    await store.delete();
    await channel.deleteKey(state.tag);
    _state = null;
    _wipe();
    return HardwareKeyOpen.password;
  }

  Future<HardwareKeyOpen> _recoverLost(
    HardwareKeyState state, {
    required bool presence,
  }) async {
    // Mid-migration with the old password still kept: if every database
    // still opens with it, nothing is lost and the app goes back to it.
    final old = state.rekeying ? await passwords.read() : null;
    if (old != null) {
      var allOpen = true;
      for (final database in await rekeyer.databases()) {
        if (database.disposable) continue;
        if (!await rekeyer.opensWith(database, old)) {
          allOpen = false;
          break;
        }
      }
      if (allOpen) {
        Logs().w('Hardware key lost mid-migration; back on the password');
        await store.delete();
        await channel.deleteKey(state.tag);
        _state = null;
        return HardwareKeyOpen.password;
      }
    }
    Logs().w('Hardware key lost: wiping local data for a new sign-in');
    await wipeLocalData();
    await passwords.delete();
    await store.delete();
    await channel.deleteKey(state.tag);
    _state = null;
    // On a device that has lost its chip too, this falls back to the
    // password; [active] says which.
    await _setUp(presence: presence);
    return HardwareKeyOpen.lostAndReset;
  }

  void _take(Uint8List dek) {
    _wipe();
    _dek = dek;
    _mediaKey = KeyHierarchy.mediaKey(dek);
    _sessionKey = KeyHierarchy.sessionKey(dek);
    _selfhostKey = KeyHierarchy.selfhostKey(dek);
  }

  void _wipe() {
    _dek?.fillRange(0, _dek!.length, 0);
    _mediaKey?.fillRange(0, _mediaKey!.length, 0);
    _sessionKey?.fillRange(0, _sessionKey!.length, 0);
    _selfhostKey?.fillRange(0, _selfhostKey!.length, 0);
    _dek = null;
    _mediaKey = null;
    _sessionKey = null;
    _selfhostKey = null;
  }

  /// Wraps the DEK under a new KEK that asks for presence or not, as the
  /// app lock is turned on or off.
  Future<void> setPresence(bool presence) async {
    final state = _state;
    final dek = _dek;
    if (state == null || dek == null || state.presence == presence) return;
    final next = await _wrapNew(dek, presence: presence);
    await store.write(next.copyWith(rekeying: state.rekeying));
    _state = next.copyWith(rekeying: state.rekeying);
    await channel.deleteKey(state.tag);
  }

  /// The media key, or null when not [active].
  @override
  Future<Uint8List?> key() async => _mediaKey;
}
