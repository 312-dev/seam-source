// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

import 'secure_store.dart';

/// The Ed25519 key that binds this device to the Seam server it claimed
/// (seam-server docs/server/setup-api.md, "Claim" and "Signing").
///
/// The server gets only [publicKeyBase64]. The 32-byte [seed] is the whole
/// secret: the signed setup API needs it, and the egress tunnel core takes
/// it as `ed25519SeedBase64` in `UseClaimedDevice` (seam-server
/// docs/tunnel/APP-INTEGRATION.md, Pairing, case 1).
class DeviceKey {
  final Uint8List seed;
  final SimpleKeyPair _pair;
  final Uint8List _public;

  DeviceKey._(this.seed, this._pair, this._public);

  static final _ed25519 = Ed25519();

  /// A key from a stored 32-byte seed (RFC 8032's private key form, what Go
  /// calls `ed25519.NewKeyFromSeed`).
  static Future<DeviceKey> fromSeed(List<int> seed) async {
    if (seed.length != 32) {
      throw ArgumentError('an Ed25519 seed is 32 bytes');
    }
    final s = Uint8List.fromList(seed);
    final pair = await _ed25519.newKeyPairFromSeed(s);
    final pub = await pair.extractPublicKey();
    return DeviceKey._(s, pair, Uint8List.fromList(pub.bytes));
  }

  /// A new key from the platform's secure random source.
  static Future<DeviceKey> generate([Random? random]) {
    final r = random ?? Random.secure();
    return fromSeed(List.generate(32, (_) => r.nextInt(256)));
  }

  Uint8List get publicKey => Uint8List.fromList(_public);

  /// Standard padded base64, as the claim's `device.public_key` and the
  /// server's `api.ParseKey` expect.
  String get publicKeyBase64 => base64.encode(_public);

  /// Standard padded base64 of [seed], for the tunnel core.
  String get seedBase64 => base64.encode(seed);

  /// The 64-byte Ed25519 signature of [message].
  Future<Uint8List> sign(List<int> message) async =>
      Uint8List.fromList((await _ed25519.sign(message, keyPair: _pair)).bytes);

  /// The code the server's landing page shows for this device after the
  /// claim (`device_fingerprint`): the first 6 bytes of SHA-256 of the raw
  /// public key, as three groups of four hex digits.
  String get fingerprint => keyFingerprint(_public);
}

/// The short, human-comparable form of a public key used everywhere in
/// Seam's server and tunnel (tunnel `proto.Fingerprint`, seamd
/// `deviceFingerprint`).
String keyFingerprint(List<int> publicKey) {
  final hex = sha256.convert(publicKey).toString();
  return '${hex.substring(0, 4)}-${hex.substring(4, 8)}-${hex.substring(8, 12)}';
}

/// Where a key is kept between launches. `read` returns null only when no
/// key was ever stored for the server; a storage failure throws
/// [SecureStoreUnavailable]. A caller never makes a new key on that error:
/// the server stays paired to the stored one.
abstract class DeviceKeyStore {
  Future<DeviceKey?> read(String serverId);
  Future<void> write(String serverId, DeviceKey key);
  Future<void> delete(String serverId);
}

/// The platform's secure storage ([selfhostSecureStorage]: Keychain,
/// Keystore-backed preferences, DPAPI), one entry per server.
class SecureDeviceKeyStore implements DeviceKeyStore {
  static const _prefix = 'dev.threeonetwo.seam.selfhost.device_key.';
  final SelfhostSecretStorage _storage;

  const SecureDeviceKeyStore([this._storage = const PlatformSelfhostStorage()]);

  @override
  Future<DeviceKey?> read(String serverId) async {
    final value = await _storage.read('device key', '$_prefix$serverId');
    if (value == null) return null;
    return await DeviceKey.fromSeed(base64.decode(value));
  }

  @override
  Future<void> write(String serverId, DeviceKey key) =>
      _storage.write('device key', '$_prefix$serverId', key.seedBase64);

  @override
  Future<void> delete(String serverId) =>
      _storage.delete('device key', '$_prefix$serverId');
}

/// In memory, for tests.
class MemoryDeviceKeyStore implements DeviceKeyStore {
  final Map<String, DeviceKey> keys = {};

  @override
  Future<DeviceKey?> read(String serverId) async => keys[serverId];

  @override
  Future<void> write(String serverId, DeviceKey key) async =>
      keys[serverId] = key;

  @override
  Future<void> delete(String serverId) async => keys.remove(serverId);
}
