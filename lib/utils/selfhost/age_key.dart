// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'bech32.dart';
import 'secure_store.dart';

/// An age (https://age-encryption.org) X25519 key pair for one server
/// export (seam-server docs/server/setup-api.md, "Moving a server").
///
/// The device makes one per archive and keeps [identity]; seamd encrypts the
/// export to [recipient] and never stores either. The import sends
/// [identity] to the new server, which decrypts the archive with it. This
/// app never encrypts or decrypts an archive itself: it derives the public
/// key (X25519 from package:cryptography) and writes both in age's Bech32
/// text forms.
class AgeKey {
  final Uint8List _secret;

  /// `AGE-SECRET-KEY-1...`, upper case, as age writes it.
  final String identity;

  /// `age1...`.
  final String recipient;

  AgeKey._(this._secret, List<int> publicKey)
    : identity = bech32EncodeBytes('age-secret-key-', _secret).toUpperCase(),
      recipient = bech32EncodeBytes('age', publicKey);

  static Future<AgeKey> _fromSecret(Uint8List secret) async =>
      AgeKey._(secret, await x25519Base(secret));

  /// A new key from the platform's secure random source.
  static Future<AgeKey> generate([Random? random]) {
    final r = random ?? Random.secure();
    return _fromSecret(
      Uint8List.fromList(List.generate(32, (_) => r.nextInt(256))),
    );
  }

  /// The key of a stored identity. Throws [FormatException] when it is not
  /// a well-formed age X25519 identity.
  static Future<AgeKey> fromIdentity(String identity) async {
    final (hrp, data) = bech32DecodeBytes(identity);
    if (hrp != 'age-secret-key-' || data.length != 32) {
      throw const FormatException('not an age X25519 identity');
    }
    return _fromSecret(Uint8List.fromList(data));
  }

  /// The 32 secret bytes, as age stores them (before X25519 clamps them).
  Uint8List get secret => Uint8List.fromList(_secret);
}

final _x25519 = X25519();

/// X25519(k, u) (RFC 7748, section 5): [scalar] and [u] are 32 bytes,
/// little-endian; [scalar] is clamped as the RFC says.
Future<Uint8List> x25519(List<int> scalar, List<int> u) async {
  final pair = await _x25519.newKeyPairFromSeed(scalar);
  final shared = await _x25519.sharedSecretKey(
    keyPair: pair,
    remotePublicKey: SimplePublicKey(u, type: KeyPairType.x25519),
  );
  return Uint8List.fromList(await shared.extractBytes());
}

/// The X25519 public key of [scalar]: X25519(k, 9).
Future<Uint8List> x25519Base(List<int> scalar) async {
  final pair = await _x25519.newKeyPairFromSeed(scalar);
  return Uint8List.fromList((await pair.extractPublicKey()).bytes);
}

/// Where export keys are kept until their archive is imported (or thrown
/// away), one per archive.
abstract class ExportKeyStore {
  Future<AgeKey?> read(String archiveId);
  Future<void> write(String archiveId, AgeKey key);
  Future<void> delete(String archiveId);
}

/// The platform's secure storage ([selfhostSecureStorage]). Only the
/// identity is stored; the recipient is derived from it. A storage failure
/// throws [SecureStoreUnavailable]; `read` returns null only when there is
/// no such key.
class SecureExportKeyStore implements ExportKeyStore {
  static const _prefix = 'dev.threeonetwo.seam.selfhost.export_key.';
  final SelfhostSecretStorage _storage;

  const SecureExportKeyStore([this._storage = const PlatformSelfhostStorage()]);

  @override
  Future<AgeKey?> read(String archiveId) async {
    final v = await _storage.read('export key', '$_prefix$archiveId');
    return v == null ? null : await AgeKey.fromIdentity(v);
  }

  @override
  Future<void> write(String archiveId, AgeKey key) =>
      _storage.write('export key', '$_prefix$archiveId', key.identity);

  @override
  Future<void> delete(String archiveId) =>
      _storage.delete('export key', '$_prefix$archiveId');
}

/// In memory, for tests.
class MemoryExportKeyStore implements ExportKeyStore {
  final Map<String, String> identities = {};

  @override
  Future<AgeKey?> read(String archiveId) async {
    final v = identities[archiveId];
    return v == null ? null : await AgeKey.fromIdentity(v);
  }

  @override
  Future<void> write(String archiveId, AgeKey key) async =>
      identities[archiveId] = key.identity;

  @override
  Future<void> delete(String archiveId) async => identities.remove(archiveId);
}
