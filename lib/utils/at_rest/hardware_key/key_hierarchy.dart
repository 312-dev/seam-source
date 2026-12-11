// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The keys under a hardware-wrapped data key.
///
/// The DEK is 32 random bytes, stored only wrapped by the KEK in the chip
/// ([HardwareKeyChannel]). Everything that encrypts takes a key of its own
/// derived from it with HKDF-SHA256 under [salt] and a label, so the DEK
/// itself never encrypts anything:
/// - [databasePassphrase]: the SQLCipher passphrase of every account's
///   database and search index (label [databaseLabel]).
/// - [mediaKey]: the at-rest key of sealed files (label [mediaLabel]).
/// - [sessionKey]: the key of the SDK's copy of each session in secure
///   storage (label [sessionLabel], `session_secrets.dart`).
/// - [selfhostKey]: the key that seals the self-hosting secrets (the
///   device seed, export identities) on Windows (label [selfhostLabel],
///   `lib/utils/selfhost/secure_store.dart`).
abstract final class KeyHierarchy {
  static const dekLength = 32;

  static final salt = utf8.encode('seam hardware key v1');
  static const databaseLabel = 'sqlcipher';
  static const mediaLabel = 'media cache';
  static const sessionLabel = 'session secrets';
  static const selfhostLabel = 'selfhost secrets';

  /// A new DEK from the system's secure random source.
  static Uint8List newDek([Random? random]) {
    final rng = random ?? Random.secure();
    return Uint8List.fromList(
      List.generate(dekLength, (_) => rng.nextInt(256)),
    );
  }

  /// HKDF-SHA256 (RFC 5869) of [dek] with [salt] and [label], 32 bytes.
  static Uint8List derive(Uint8List dek, String label) {
    if (dek.length != dekLength) {
      throw ArgumentError.value(dek.length, 'dek', 'must be 32 bytes');
    }
    final prk = Hmac(sha256, salt).convert(dek).bytes;
    // One block of HKDF-Expand is 32 bytes, all each key needs.
    final okm = Hmac(sha256, prk).convert([...utf8.encode(label), 1]).bytes;
    return Uint8List.fromList(okm);
  }

  /// The SQLCipher passphrase: the derived key in base64url, the same form
  /// as the random password it replaces, so the database helpers that take
  /// a passphrase string take this one unchanged.
  static String databasePassphrase(Uint8List dek) =>
      base64UrlEncode(derive(dek, databaseLabel));

  static Uint8List mediaKey(Uint8List dek) => derive(dek, mediaLabel);

  static Uint8List sessionKey(Uint8List dek) => derive(dek, sessionLabel);

  static Uint8List selfhostKey(Uint8List dek) => derive(dek, selfhostLabel);
}
