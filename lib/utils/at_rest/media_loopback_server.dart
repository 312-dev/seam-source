// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fluffychat/utils/at_rest/at_rest_cipher.dart';
import 'package:matrix/matrix.dart';

/// Hands decrypted media to a player that only reads files or URLs, without
/// a decrypted copy on disk: an HTTP server on 127.0.0.1 that decrypts a
/// sealed file ([AtRestCipher]) as it is read, or serves bytes held in
/// memory, with byte ranges so the player can seek.
///
/// It listens on a port the system picks. Each run of the app has its own
/// random token, the first segment of every address it gives out; any other
/// request gets 404. So another app on the device can reach the port but
/// cannot name a file.
class MediaLoopbackServer {
  MediaLoopbackServer({this.maxMemoryBytes = 256 * 1024 * 1024});

  static final shared = MediaLoopbackServer();

  /// The most bytes [serveBytes] keeps at once; the entries served longest
  /// ago go first.
  final int maxMemoryBytes;

  /// The most sealed files it serves at once.
  static const maxFiles = 64;

  static final _random = Random.secure();
  static String _randomToken(int bytes) => base64Url
      .encode(List.generate(bytes, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  final String _token = _randomToken(32);
  HttpServer? _server;
  Future<HttpServer>? _starting;

  /// Entries by id, the one served longest ago first.
  final _entries = <String, _Entry>{};

  Future<HttpServer> _ensureServer() {
    final running = _server;
    if (running != null) return Future.value(running);
    return _starting ??= () async {
      try {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen(
          _handle,
          onDone: () => _server = null,
          onError: (Object e, StackTrace s) {
            Logs().w('Media loopback server failed', e, s);
            _server = null;
          },
        );
        return _server = server;
      } finally {
        _starting = null;
      }
    }();
  }

  Future<Uri> _add(_Entry entry) async {
    final server = await _ensureServer();
    final id = _randomToken(12);
    _entries[id] = entry;
    _trim();
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      pathSegments: [_token, id, entry.name],
    );
  }

  void _trim() {
    var files = _entries.values.whereType<_FileEntry>().length;
    var memory = _entries.values.whereType<_BytesEntry>().fold<int>(
      0,
      (sum, entry) => sum + entry.bytes.length,
    );
    for (final id in _entries.keys.toList()) {
      final entry = _entries[id]!;
      if (entry is _FileEntry && files > maxFiles) {
        _entries.remove(id);
        files--;
      } else if (entry is _BytesEntry && memory > maxMemoryBytes) {
        _entries.remove(id);
        memory -= entry.bytes.length;
      }
    }
  }

  /// An address that serves the content of the sealed [file], decrypted
  /// with [cipher] as it is read, as [mimeType]. [name] ends the address,
  /// for players that go by the file extension.
  Future<Uri> serveSealedFile(
    File file,
    AtRestCipher cipher, {
    required String name,
    required String mimeType,
  }) => _add(_FileEntry(file, cipher, _safeName(name), mimeType));

  /// An address that serves [bytes] as [mimeType], held in memory until
  /// [release] or until newer entries need the room.
  Future<Uri> serveBytes(
    Uint8List bytes, {
    required String name,
    required String mimeType,
  }) => _add(_BytesEntry(bytes, _safeName(name), mimeType));

  /// Stops serving [uri].
  void release(Uri uri) {
    final segments = uri.pathSegments;
    if (segments.length >= 2) _entries.remove(segments[1]);
  }

  /// Stops the server and forgets every entry.
  Future<void> close() async {
    _entries.clear();
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  static String _safeName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'media' : cleaned;
  }

  static bool _sameToken(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final segments = request.uri.pathSegments;
      final entry = segments.length == 3 && _sameToken(segments[0], _token)
          ? _entries[segments[1]]
          : null;
      if (entry == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }
      // Served most recently now, so it is trimmed last.
      _entries.remove(segments[1]);
      _entries[segments[1]] = entry;

      final length = await entry.length();
      final range = parseByteRange(
        request.headers.value(HttpHeaders.rangeHeader),
        length,
      );
      response.headers
        ..contentType = ContentType.parse(entry.mimeType)
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..set(HttpHeaders.cacheControlHeader, 'no-store');
      if (range == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        await response.close();
        return;
      }
      final (start, end) = range;
      if (request.headers.value(HttpHeaders.rangeHeader) != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${end - 1}/$length',
        );
      }
      response.contentLength = end - start;
      if (request.method == 'GET') {
        await response.addStream(entry.read(start, end));
      }
      await response.close();
    } catch (e, s) {
      // Mostly a player that stopped reading and closed the connection.
      Logs().d('Media loopback request ended early', e, s);
      try {
        await response.close();
      } catch (_) {}
    }
  }
}

/// The bytes from the first up to the second (exclusive) that the HTTP
/// `Range` header [header] asks for out of [length]; all of them without
/// one. Null when the range cannot be served. Only a single range is
/// understood; a header with several is served as its first.
(int, int)? parseByteRange(String? header, int length) {
  if (header == null) return (0, length);
  final match = RegExp(r'^bytes=(\d*)-(\d*)').firstMatch(header.trim());
  if (match == null) return (0, length);
  final first = match.group(1)!;
  final last = match.group(2)!;
  if (first.isEmpty) {
    if (last.isEmpty) return null;
    final suffix = int.parse(last);
    if (suffix == 0) return null;
    return (max(0, length - suffix), length);
  }
  final start = int.parse(first);
  if (start >= length) return null;
  final end = last.isEmpty ? length : min(length, int.parse(last) + 1);
  if (end <= start) return null;
  return (start, end);
}

sealed class _Entry {
  final String name;
  final String mimeType;
  _Entry(this.name, this.mimeType);

  Future<int> length();
  Stream<List<int>> read(int start, int end);
}

class _FileEntry extends _Entry {
  final File file;
  final AtRestCipher cipher;
  _FileEntry(this.file, this.cipher, super.name, super.mimeType);

  @override
  Future<int> length() => AtRestCipher.contentLength(file);

  @override
  Stream<List<int>> read(int start, int end) =>
      cipher.readRange(file, start, end);
}

class _BytesEntry extends _Entry {
  final Uint8List bytes;
  _BytesEntry(this.bytes, super.name, super.mimeType);

  @override
  Future<int> length() async => bytes.length;

  @override
  Stream<List<int>> read(int start, int end) =>
      Stream.value(Uint8List.sublistView(bytes, start, end));
}
