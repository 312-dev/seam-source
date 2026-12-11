// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:flutter/foundation.dart' show kDebugMode;

import 'seamd_client.dart' show tunnelKeyFingerprint;

/// The custom scheme of the app (`android/app/build.gradle.kts`,
/// `ios/Runner/Info.plist`).
const seamScheme = 'dev.threeonetwo.seam';

/// Hosts whose `https://<host>/pair#...` links the app accepts as App Links
/// and Universal Links. `seam.312.dev` is a placeholder until the domain is
/// confirmed (seam-server docs/integration-notes.md, "Needs Grayson" 6);
/// seamd uses `SEAM_PAIR_LINK_HOST` for the same value.
const pairLinkHosts = {'seam.312.dev'};

/// Why a link was refused. The app shows one generic "This link can't be
/// used" screen; the reason is for logs and tests.
enum PairLinkError {
  notALink,
  wrongScheme,
  unexpectedHost,
  wrongPath,
  unsupportedVersion,
  missingServer,
  badServer,
  badKey,
  ambiguous,

  /// The nonce `n` is not 16 bytes of unpadded base64url.
  badNonce,

  /// The server is plain http, which only a debug build accepts, and only
  /// for this machine (loopback).
  insecureServer,
}

class PairLinkException implements Exception {
  final PairLinkError reason;
  const PairLinkException(this.reason);

  @override
  String toString() => 'PairLinkException(${reason.name})';
}

/// A parsed pairing link. Nothing in it is trusted until [PairingTrust]
/// says so (FINDINGS S-19).
sealed class PairLink {
  /// The server the link names: `https://<host>` (or `http://` for a local
  /// test server), with no path, query or fragment.
  final Uri server;

  /// Whether it came as the https App Link form (parameters in the
  /// fragment) rather than the custom scheme.
  final bool appLink;

  const PairLink(this.server, {required this.appLink});

  String get host => server.host;
}

/// A server's "Open in Seam" link (`v=1`): claim the server at [server].
///
/// seamd's landing page writes it (`openPage` in
/// `server/cmd/seamd/front.go`) as
/// `dev.threeonetwo.seam://pair?v=1&u=<server>[&c=<code>]`, or as
/// `https://<SEAM_PAIR_LINK_HOST>/pair#v=1&u=...` when that is set.
class ClaimLink extends PairLink {
  /// The one-time claim code (first-browser variant), or null when the
  /// server was deployed with the claim secret the app holds.
  final String? code;

  /// The claim-secret variant's nonce `n`, binding the link to the secret
  /// of one deploy (`pairNonce` in `pairing_trust.dart`), or null.
  final String? nonce;

  /// The link's `u` after URL decoding, exactly as given: the string the
  /// server put under [nonce].
  final String rawServer;

  const ClaimLink(
    super.server, {
    required super.appLink,
    required this.rawServer,
    this.code,
    this.nonce,
  });
}

/// A tunnel pairing link for this device as another egress device
/// (`proto.PairLink` in the tunnel: `u`, `t`, `k`).
class TunnelPairLink extends PairLink {
  final String token;

  /// The daemon's key, unpadded base64url, as in the link.
  final String serverKey;

  /// [serverKey]'s fingerprint, computed here without the network: the code
  /// the user compares with the server's page.
  final String fingerprint;

  const TunnelPairLink(
    super.server, {
    required super.appLink,
    required this.token,
    required this.serverKey,
    required this.fingerprint,
  });
}

/// Parses [input] as a Seam pairing link. Accepts only
/// `dev.threeonetwo.seam://pair?...` and `https://<pairLinkHosts>/pair#...`;
/// throws [PairLinkException] for anything else, including links whose
/// server address is not a bare http(s) origin.
PairLink parsePairLink(
  String input, {
  Set<String> hosts = pairLinkHosts,
  bool allowLoopbackHttp = kDebugMode,
}) {
  // Every refusal is a PairLinkException: dart:core's parsers throw
  // FormatException (bad percent escapes, a port past int's range) and
  // ArgumentError on input this function does not otherwise screen.
  try {
    return _parsePairLink(input, hosts, allowLoopbackHttp);
  } on PairLinkException {
    rethrow;
  } on FormatException {
    throw const PairLinkException(PairLinkError.notALink);
  } on ArgumentError {
    throw const PairLinkException(PairLinkError.notALink);
  }
}

PairLink _parsePairLink(
  String input,
  Set<String> hosts,
  bool allowLoopbackHttp,
) {
  final Uri uri;
  try {
    uri = Uri.parse(input.trim());
  } on FormatException {
    throw const PairLinkException(PairLinkError.notALink);
  }
  final Map<String, String> params;
  final bool appLink;
  switch (uri.scheme) {
    case seamScheme:
      // dev.threeonetwo.seam://pair?... : "pair" is the host.
      if (uri.host != 'pair' || (uri.path != '' && uri.path != '/')) {
        throw const PairLinkException(PairLinkError.wrongPath);
      }
      if (uri.hasFragment && uri.fragment.isNotEmpty) {
        throw const PairLinkException(PairLinkError.ambiguous);
      }
      params = _single(uri.query);
      appLink = false;
    case 'https':
      if (!hosts.contains(uri.host.toLowerCase()) ||
          uri.hasPort && uri.port != 443 ||
          uri.userInfo.isNotEmpty) {
        throw const PairLinkException(PairLinkError.unexpectedHost);
      }
      if (uri.path != '/pair') {
        throw const PairLinkException(PairLinkError.wrongPath);
      }
      // Parameters ride in the fragment so the host never receives them; a
      // query would have been sent to the web server.
      if (uri.query.isNotEmpty) {
        throw const PairLinkException(PairLinkError.ambiguous);
      }
      params = _single(uri.fragment);
      appLink = true;
    case '':
      throw const PairLinkException(PairLinkError.notALink);
    default:
      throw const PairLinkException(PairLinkError.wrongScheme);
  }

  final server = _server(params['u']);
  if (!isAllowedServer(server, allowLoopbackHttp: allowLoopbackHttp)) {
    throw const PairLinkException(PairLinkError.insecureServer);
  }
  final t = params['t'];
  final k = params['k'];
  if (t != null || k != null) {
    if (params.containsKey('v') || params.containsKey('c')) {
      throw const PairLinkException(PairLinkError.ambiguous);
    }
    if (t == null || t.isEmpty || k == null || k.isEmpty) {
      throw const PairLinkException(PairLinkError.badKey);
    }
    final String fp;
    try {
      fp = tunnelKeyFingerprint(k);
    } on FormatException {
      throw const PairLinkException(PairLinkError.badKey);
    }
    return TunnelPairLink(
      server,
      appLink: appLink,
      token: t,
      serverKey: k,
      fingerprint: fp,
    );
  }
  if (params['v'] != '1') {
    throw const PairLinkException(PairLinkError.unsupportedVersion);
  }
  final c = params['c'];
  final n = params['n'];
  if (c != null && c.isNotEmpty && n != null) {
    throw const PairLinkException(PairLinkError.ambiguous);
  }
  if (n != null && !RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(n)) {
    throw const PairLinkException(PairLinkError.badNonce);
  }
  return ClaimLink(
    server,
    appLink: appLink,
    rawServer: params['u']!,
    code: c == null || c.isEmpty ? null : c,
    nonce: n,
  );
}

/// Query-string parameters, refusing a key given twice (a second `u` could
/// make two parsers see two servers).
Map<String, String> _single(String query) {
  final out = <String, String>{};
  if (query.isEmpty) return out;
  for (final part in query.split('&')) {
    if (part.isEmpty) continue;
    final i = part.indexOf('=');
    final String k, v;
    try {
      k = Uri.decodeQueryComponent(i < 0 ? part : part.substring(0, i));
      v = i < 0 ? '' : Uri.decodeQueryComponent(part.substring(i + 1));
    } on ArgumentError {
      throw const PairLinkException(PairLinkError.notALink);
    } on FormatException {
      // Escapes that are not UTF-8 (%FF, %C0%AF, a cut-off sequence).
      throw const PairLinkException(PairLinkError.notALink);
    }
    if (out.containsKey(k)) {
      throw const PairLinkException(PairLinkError.ambiguous);
    }
    out[k] = v;
  }
  return out;
}

Uri _server(String? u) {
  if (u == null || u.isEmpty) {
    throw const PairLinkException(PairLinkError.missingServer);
  }
  final Uri s;
  try {
    s = Uri.parse(u);
  } on FormatException {
    throw const PairLinkException(PairLinkError.badServer);
  }
  if ((s.scheme != 'https' && s.scheme != 'http') ||
      s.host.isEmpty ||
      s.userInfo.isNotEmpty ||
      (s.path != '' && s.path != '/') ||
      s.hasQuery ||
      s.hasFragment) {
    throw const PairLinkException(PairLinkError.badServer);
  }
  try {
    if (s.hasPort && (s.port < 1 || s.port > 65535)) {
      throw const PairLinkException(PairLinkError.badServer);
    }
    return Uri(
      scheme: s.scheme,
      host: s.host.toLowerCase(),
      port: s.hasPort ? s.port : null,
    );
  } on FormatException {
    // A port too big for an int.
    throw const PairLinkException(PairLinkError.badServer);
  }
}

/// Whether the app may talk to [server] at all: https anywhere; plain http
/// only when [allowLoopbackHttp] (a debug build) and only to this machine
/// (`localhost`, 127.0.0.0/8, `::1`), for a local test server. The claim
/// answer carries the owner's password and token, so a release build never
/// sends it in clear.
bool isAllowedServer(Uri server, {bool allowLoopbackHttp = kDebugMode}) {
  final scheme = server.scheme.toLowerCase();
  if (scheme == 'https') return server.host.isNotEmpty;
  if (scheme != 'http' || !allowLoopbackHttp) return false;
  final h = server.host.toLowerCase();
  return h == 'localhost' ||
      h == '::1' ||
      RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(h);
}
