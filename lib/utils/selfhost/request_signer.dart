// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'device_key.dart';

/// The byte string a device signs for one setup or management call, as
/// seamd's `api.Payload` builds it (seam-server
/// `server/internal/api/auth.go`):
///
///     seam-v1\n<METHOD>\n<path?query>\n<Seam-Time>\n<hex sha256(body)>
///
/// [pathQuery] is the request URI exactly as sent (Go's
/// `URL.RequestURI()`): the escaped path plus `?query` when there is one.
List<int> signingPayload(
  String method,
  String pathQuery,
  int timeMs,
  List<int> body,
) => utf8.encode(
  'seam-v1\n$method\n$pathQuery\n$timeMs\n${sha256.convert(body)}',
);

/// The request URI Go's `URL.RequestURI()` gives for [uri]: the encoded path
/// (`/` when empty) and `?query` when the query is not empty.
String requestUri(Uri uri) {
  final path = uri.path.isEmpty ? '/' : uri.path;
  return uri.hasQuery && uri.query.isNotEmpty ? '$path?${uri.query}' : path;
}

/// Signs calls for one claimed device and keeps the replay rules the server
/// enforces: every `Seam-Time` is strictly greater than the last one this
/// signer issued, and within `api.MaxSkew` (5 minutes) of the server's
/// clock once [serverOffset] has been learned from a refusal.
class RequestSigner {
  final DeviceKey key;
  final String deviceId;
  final DateTime Function() _now;

  /// Added to the local clock: the server's clock minus this one, learned
  /// from the `Date` header of a `clock_skew` or `replayed` refusal.
  Duration serverOffset = Duration.zero;
  int _last = 0;

  RequestSigner({
    required this.key,
    required this.deviceId,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The next `Seam-Time`: the (offset) clock, or one past the last issued
  /// time when the clock has not moved past it.
  int nextTime() {
    final t = _now().add(serverOffset).millisecondsSinceEpoch;
    _last = t > _last ? t : _last + 1;
    return _last;
  }

  /// The three headers for a call.
  Future<Map<String, String>> headers(
    String method,
    Uri uri,
    List<int> body,
  ) async {
    final ms = nextTime();
    final sig = await key.sign(
      signingPayload(method, requestUri(uri), ms, body),
    );
    return {
      'Seam-Device': deviceId,
      'Seam-Time': '$ms',
      'Seam-Signature': base64.encode(sig),
    };
  }
}
