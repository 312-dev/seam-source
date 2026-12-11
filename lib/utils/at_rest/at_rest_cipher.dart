// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:webcrypto/webcrypto.dart';

/// Seals the files Seam keeps of decrypted chat content (media, thumbnails,
/// transcripts) so that what is on disk is useless without the at-rest key
/// ([AtRestKey]).
///
/// A sealed file is the 8 bytes `SEAMAR01`, 8 bytes naming the key (the
/// start of an HMAC of a fixed label under it), a 16-byte counter block, then
/// the content under AES-256-CTR. The first 8 bytes of the counter block are
/// random per file and the last 8 count 16-byte blocks from zero, the layout
/// Matrix uses for attachments, so any range of the content can be decrypted
/// on its own: [readRange] serves a video player's seeks that way. AES comes
/// from BoringSSL through webcrypto, which every platform build already
/// carries and which `flutter test` builds for the host.
///
/// It protects what the files say, not that they are unchanged: a file that
/// was altered decrypts to other bytes, which the image or video decoder then
/// rejects. Received attachments are checked against their event's hash
/// before they are sealed. A file sealed under another key is told apart by
/// its key name and does not open.
class AtRestCipher {
  final Uint8List _key;
  final Uint8List _keyId;
  Future<AesCtrSecretKey>? _aes;

  AtRestCipher(Uint8List key)
    : _key = key,
      _keyId = Uint8List.fromList(
        Hmac(sha256, key).convert(ascii.encode('seam at-rest key id')).bytes,
      ).sublist(0, keyIdLength) {
    if (key.length != 32) {
      throw ArgumentError.value(key.length, 'key', 'must be 32 bytes');
    }
  }

  static final Uint8List magic = ascii.encode('SEAMAR01');
  static const keyIdLength = 8;
  static const ivLength = 16;
  static const _ivStart = 8 + keyIdLength;
  static const headerLength = _ivStart + ivLength;
  static const _blockLength = 16;

  /// Whether [bytes] begin as a sealed file does.
  static bool isSealed(List<int> bytes) {
    if (bytes.length < headerLength) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  /// Whether the file at [file] begins as a sealed file does.
  static Future<bool> isSealedFile(File file) async {
    try {
      final head = await file
          .openRead(0, headerLength)
          .fold<List<int>>([], (all, chunk) => all..addAll(chunk));
      return isSealed(head);
    } on FileSystemException {
      return false;
    }
  }

  static final _random = Random.secure();

  static Uint8List _newIv() {
    final iv = Uint8List(ivLength);
    for (var i = 0; i < 8; i++) {
      iv[i] = _random.nextInt(256);
    }
    return iv;
  }

  /// The counter block of the 16-byte block [block] of a file whose first
  /// counter block is [iv].
  static Uint8List counterAt(Uint8List iv, int block) {
    final counter = Uint8List.fromList(iv);
    final view = ByteData.sublistView(counter);
    view.setUint64(8, view.getUint64(8) + block);
    return counter;
  }

  /// [input] run through AES-256-CTR from the counter block [counter], whose
  /// last 8 bytes count blocks.
  Future<Uint8List> _ctr(Uint8List input, Uint8List counter) async {
    final aes = await (_aes ??= AesCtrSecretKey.importRawKey(_key));
    return aes.encryptBytes(input, counter, 64);
  }

  /// [plain] sealed.
  Future<Uint8List> seal(Uint8List plain) async {
    final iv = _newIv();
    final body = await _ctr(plain, iv);
    return Uint8List(headerLength + body.length)
      ..setAll(0, magic)
      ..setAll(magic.length, _keyId)
      ..setAll(_ivStart, iv)
      ..setAll(headerLength, body);
  }

  bool _isOurs(List<int> header) {
    if (!isSealed(header)) return false;
    for (var i = 0; i < keyIdLength; i++) {
      if (header[magic.length + i] != _keyId[i]) return false;
    }
    return true;
  }

  /// The content of [sealed], or null when it is not a file sealed under
  /// this key.
  Future<Uint8List?> open(Uint8List sealed) async {
    if (!_isOurs(sealed)) return null;
    final iv = Uint8List.sublistView(sealed, _ivStart, headerLength);
    return _ctr(Uint8List.sublistView(sealed, headerLength), iv);
  }

  /// Writes [plain] sealed to [file], beside it first and then renamed, so
  /// a reader never finds half a file.
  Future<File> writeFile(File file, Uint8List plain) async {
    final partial = File('${file.path}.part');
    await partial.writeAsBytes(await seal(plain), flush: true);
    return partial.rename(file.path);
  }

  /// The content of the sealed [file], or null when it is missing or not
  /// sealed under this key.
  Future<Uint8List?> readFile(File file) async {
    try {
      return await open(await file.readAsBytes());
    } on FileSystemException {
      return null;
    }
  }

  /// The length of the content of the sealed [file].
  static Future<int> contentLength(File file) async =>
      max(0, await file.length() - headerLength);

  /// The content bytes from [start] up to [end] (exclusive) of the sealed
  /// [file], decrypted [chunk] bytes at a time. Fails with a
  /// [FileSystemException] when [file] is not sealed under this key.
  Stream<List<int>> readRange(
    File file,
    int start,
    int end, {
    int chunk = 1 << 20,
  }) async* {
    if (end <= start) return;
    final handle = await file.open();
    try {
      final header = await handle.read(headerLength);
      if (!_isOurs(header)) {
        throw FileSystemException('Not sealed under this key', file.path);
      }
      final iv = Uint8List.sublistView(header, _ivStart, headerLength);
      // Whole blocks are decrypted; the bytes before [start] in the first
      // one are dropped.
      var position = start - start % _blockLength;
      final alignedChunk = max(_blockLength, chunk - chunk % _blockLength);
      while (position < end) {
        final length = min(alignedChunk, end - position);
        await handle.setPosition(headerLength + position);
        final sealed = await handle.read(length);
        if (sealed.isEmpty) break;
        final plain = await _ctr(
          sealed,
          counterAt(iv, position ~/ _blockLength),
        );
        final skip = position < start ? start - position : 0;
        yield Uint8List.sublistView(plain, skip);
        position += sealed.length;
      }
    } finally {
      await handle.close();
    }
  }
}
