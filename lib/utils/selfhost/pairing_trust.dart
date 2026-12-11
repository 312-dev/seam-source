// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'pair_link.dart';

/// How a pairing link reached the app.
enum PairLinkSource {
  /// The callback of the Render deploy session this app opened
  /// (`flutter_web_auth_2` returned it), while [DeploySession] is live.
  deploySession,

  /// A link the app asked the server for (another device of the user's,
  /// APP-INTEGRATION.md case 2).
  requested,

  /// Tapped, scanned or pasted: anything the app did not ask for.
  external,

  /// Received while the app was in the background or from a notification.
  background,
}

/// The deploy the app started at S5, kept in its own state: when it began,
/// the claim secret it put in the Blueprint (variant `secret`), and the
/// hosts the new server can have.
///
/// The claim secret goes only to a server this session names
/// ([namesServer]), only from the session's own callback, and only after
/// the user confirms the host (security pass 3, A-1 and A-3).
class DeploySession {
  final DateTime startedAt;
  final String? claimSecret;

  /// The hosts the deployed service can have: Render gives a web service
  /// `<name>.onrender.com`, the name being the Blueprint's service name plus
  /// a suffix Render picks, one DNS label.
  final RegExp expectedHost;

  /// How long a deploy callback is accepted after the session began.
  static const maxAge = Duration(hours: 2);

  static final renderHost = RegExp(
    r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.onrender\.com$',
  );

  DeploySession({
    required this.startedAt,
    this.claimSecret,
    RegExp? expectedHost,
  }) : expectedHost = expectedHost ?? renderHost;

  bool isLive(DateTime now) =>
      !now.isBefore(startedAt) && now.difference(startedAt) <= maxAge;

  /// Whether [server] can be the service this session deployed: a host
  /// [expectedHost] matches, over https on its default port. (A debug build
  /// can point a session at a loopback test server over http, which the
  /// parser lets through only there.)
  bool namesServer(Uri server) =>
      expectedHost.hasMatch(server.host.toLowerCase()) &&
      (server.scheme == 'http' || !server.hasPort);
}

/// Which button of the "Connect to this server?" screen is filled. The
/// mockup (`test/mockups/egress_pair_confirm_test.dart` on the tunnel
/// branch) fills Cancel so connecting is never the default; Grayson has
/// not ruled on it yet, so the screen reads it from here.
enum ConfirmEmphasis { cancelFilled, connectFilled }

const pairConfirmEmphasis = ConfirmEmphasis.cancelFilled;

/// What the app does with a link (FINDINGS S-19, APP-INTEGRATION.md
/// "Confirming the server").
sealed class PairingDecision {
  const PairingDecision();
}

/// Go ahead: the link is the one the app expected, or the user confirmed
/// it.
class PairTrusted extends PairingDecision {
  final PairLink link;

  /// The claim code to send: the link's own code, or, for the confirmed
  /// callback of the deploy session that names this server, that session's
  /// claim secret.
  final String? claimCode;

  /// For a tunnel link, the host it must name (`expectedServer` in `Pair`).
  final Uri? expectedServer;

  const PairTrusted(this.link, {this.claimCode, this.expectedServer});
}

/// Show the full-screen confirmation first. [fingerprint] is shown when the
/// link carries the server's key (tunnel links); a claim link has none, so
/// the screen shows the host and the code is compared after the claim.
class PairNeedsConfirmation extends PairingDecision {
  final PairLink link;
  final String host;
  final String? fingerprint;
  final ConfirmEmphasis emphasis;

  /// Set when the link is plain `http`: only a debug build's loopback test
  /// server gets this far.
  final bool insecure;

  /// The deploy session whose callback this is and which names this
  /// server, or null. Only then does [confirmPairing] add its claim secret.
  final DeploySession? deploy;

  const PairNeedsConfirmation(
    this.link, {
    required this.host,
    this.fingerprint,
    this.emphasis = pairConfirmEmphasis,
    this.insecure = false,
    this.deploy,
  });
}

/// Do nothing with it.
class PairRefused extends PairingDecision {
  final String reason;
  const PairRefused(this.reason);
}

/// Decides whether [link] may be used as is, needs the user's confirmation,
/// or is refused. Nothing about the server is trusted before this returns
/// [PairTrusted] or the user confirms a [PairNeedsConfirmation].
///
/// Every claim link is confirmed, the deploy session's callback too: a page
/// inside the auth session can send the callback as well as the server's
/// own landing page can. Only a callback whose server [deploy] names
/// carries the session, so only it can get the claim secret.
PairingDecision decidePairing(
  PairLink link, {
  required PairLinkSource source,
  DeploySession? deploy,
  Uri? expectedServer,
  required DateTime now,
}) {
  PairNeedsConfirmation confirm({DeploySession? bound}) =>
      PairNeedsConfirmation(
        link,
        host: link.server.hasPort
            ? '${link.host}:${link.server.port}'
            : link.host,
        fingerprint: link is TunnelPairLink ? link.fingerprint : null,
        insecure: link.server.scheme != 'https',
        deploy: bound,
      );

  switch (source) {
    case PairLinkSource.requested:
      if (link is! TunnelPairLink) {
        return const PairRefused('a requested link is a tunnel link');
      }
      if (expectedServer == null || !_sameOrigin(link.server, expectedServer)) {
        return const PairRefused('the link names another server');
      }
      return PairTrusted(link, expectedServer: expectedServer);
    case PairLinkSource.deploySession:
      if (link is ClaimLink &&
          deploy != null &&
          deploy.isLive(now) &&
          deploy.namesServer(link.server)) {
        final secret = deploy.claimSecret;
        if (link.code == null && secret == null) {
          return const PairRefused('no claim code and no claim secret');
        }
        // A link without its own code gets the secret only with the nonce
        // the server derived from that secret.
        if (link.code != null || _nonceMatches(secret!, link)) {
          return confirm(bound: deploy);
        }
      }
      return confirm();
    case PairLinkSource.external:
    case PairLinkSource.background:
      // Never auto-pair from outside the app or from the background.
      return confirm();
  }
}

/// After the user taps Connect on [shown]: the claim code for a claim link
/// (its own; or, when [shown] is the callback of a deploy session that
/// names this server and is still live at [now], that session's claim
/// secret), or the pinned fingerprint for a tunnel link
/// (`ExpectedFingerprint`).
PairTrusted confirmPairing(
  PairNeedsConfirmation shown, {
  required DateTime now,
}) {
  final link = shown.link;
  if (link is ClaimLink) {
    final d = shown.deploy;
    final s = d?.claimSecret;
    final secret =
        d != null &&
            s != null &&
            d.isLive(now) &&
            d.namesServer(link.server) &&
            _nonceMatches(s, link)
        ? s
        : null;
    return PairTrusted(link, claimCode: link.code ?? secret);
  }
  return PairTrusted(link);
}

/// The pair link nonce of a claim-secret deploy (seam-server
/// docs/server/setup-api.md, "Pair link nonce"): the first 16 bytes of
/// HMAC-SHA256 keyed with the claim secret over `seam-pair-nonce-v1\n` and
/// the link's `u` as given, unpadded base64url.
String pairNonce(String claimSecret, String u) {
  final mac = Hmac(
    sha256,
    utf8.encode(claimSecret),
  ).convert(utf8.encode('seam-pair-nonce-v1\n$u')).bytes;
  return base64Url.encode(mac.sublist(0, 16)).replaceAll('=', '');
}

bool _nonceMatches(String secret, ClaimLink link) {
  final n = link.nonce;
  if (n == null) return false;
  final want = pairNonce(secret, link.rawServer);
  if (want.length != n.length) return false;
  var diff = 0;
  for (var i = 0; i < want.length; i++) {
    diff |= want.codeUnitAt(i) ^ n.codeUnitAt(i);
  }
  return diff == 0;
}

bool _sameOrigin(Uri a, Uri b) =>
    a.scheme == b.scheme &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    a.port == b.port;
