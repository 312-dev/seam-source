// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/at_rest/at_rest_cipher.dart';

/// Where the at-rest key comes from. One implementation today
/// ([DatabasePasswordKeySource]); a key held by the Secure Enclave or the
/// TPM is meant to slot in here without its users changing.
abstract interface class AtRestKeySource {
  /// The 32-byte key, or null when this device has none (its database is
  /// stored unencrypted). Callers keep nothing on disk without a key.
  Future<Uint8List?> key();
}

/// Derives the at-rest key from the SQLCipher password of the chat
/// database, so both are as safe as the secure storage that holds that
/// password. The database builder hands the password over as it opens the
/// first database ([provide]); [key] waits for it.
class DatabasePasswordKeySource implements AtRestKeySource {
  /// How long [key] waits for a database to open before it answers null.
  final Duration wait;

  DatabasePasswordKeySource({this.wait = const Duration(seconds: 30)});

  final _password = Completer<String?>();
  Uint8List? _key;

  /// Called by the database builder with the database password, or null
  /// when the database is stored unencrypted. Only the first call counts:
  /// every account's database shares one password.
  void provide(String? password) {
    if (!_password.isCompleted) _password.complete(password);
  }

  @override
  Future<Uint8List?> key() async {
    final known = _key;
    if (known != null) return known;
    final password = await _password.future.timeout(
      wait,
      onTimeout: () => null,
    );
    if (password == null) return null;
    return _key ??= deriveAtRestKey(password);
  }
}

/// HKDF-SHA256 (RFC 5869) of [password] with a fixed salt and label: a key
/// of its own, so the database password itself is never used to encrypt
/// files.
Uint8List deriveAtRestKey(String password) {
  final prk = Hmac(
    sha256,
    utf8.encode('seam at-rest v1'),
  ).convert(utf8.encode(password)).bytes;
  // One block of HKDF-Expand is 32 bytes, all the key needs.
  final okm = Hmac(
    sha256,
    prk,
  ).convert([...utf8.encode('media cache'), 1]).bytes;
  return Uint8List.fromList(okm);
}

/// The at-rest key of this app.
abstract class AtRestKey {
  static final database = DatabasePasswordKeySource();

  /// Replaced in tests and, later, by a hardware-held key.
  static AtRestKeySource source = database;

  /// A cipher with the at-rest key, or null when there is no key.
  static Future<AtRestCipher?> cipher() async {
    final key = await source.key();
    return key == null ? null : AtRestCipher(key);
  }
}

/// A key source that answers at once, for tests.
class FixedAtRestKeySource implements AtRestKeySource {
  final Uint8List? value;
  const FixedAtRestKeySource(this.value);

  @override
  Future<Uint8List?> key() async => value;
}
