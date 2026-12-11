// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// The Fastmail bridge's per-account settings, as the email bridge
/// (matrix-email-bridge) serves them:
///
/// - `GET {homeserver}/_matrix/client/unstable/net.graysons.bridge/
///   fastmail/v3/settings` answers `{"quote_replies": bool}`: whether an
///   email sent as a reply quotes the email it answers below the text, as
///   mail apps do ("On ..., ... wrote:" and the quoted lines). On by
///   default.
/// - `PUT` on the same path with `{"quote_replies": bool}` stores it and
///   answers with the settings as they now are.
/// - 400 `M_BAD_JSON` for a body it cannot read; 404 `M_NOT_FOUND` when the
///   account has no Fastmail login or the bridge predates the endpoint.
library;

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:matrix/matrix.dart';

const _bridge = 'fastmail';
const _api = ['v3'];
const _path = ['settings'];
const _quoteReplies = 'quote_replies';

/// The Fastmail bridge settings of one account, through the provisioning
/// proxy with that account's access token.
class FastmailSettings {
  final BridgeProvisioning api;

  const FastmailSettings(this.api);

  /// The settings of [client]'s account; null while it is not logged in.
  /// Made for each use, so the request carries the current access token.
  static FastmailSettings? forClient(Client client) {
    final homeserver = client.homeserver;
    final accessToken = client.accessToken;
    final userId = client.userID;
    if (homeserver == null || accessToken == null || userId == null) {
      return null;
    }
    return FastmailSettings(
      BridgeProvisioning(
        httpClient: client.httpClient,
        homeserver: homeserver,
        accessToken: accessToken,
        userId: userId,
      ),
    );
  }

  static bool _read(Map<String, Object?> json) {
    final value = json[_quoteReplies];
    if (value is bool) return value;
    throw BridgeProvisioningException(
      _bridge,
      error: '$_quoteReplies is not a boolean',
    );
  }

  /// Whether replies quote the email they answer. Throws a
  /// [BridgeProvisioningException] when the bridge cannot say: 404 when
  /// the account has no Fastmail login or the bridge has no such setting.
  Future<bool> quoteReplies() async =>
      _read(await api.request(_bridge, 'GET', api: _api, path: _path));

  /// Stores [value] and returns what the bridge now has. Throws a
  /// [BridgeProvisioningException] when it was not stored.
  Future<bool> setQuoteReplies(bool value) async => _read(
    await api.request(
      _bridge,
      'PUT',
      api: _api,
      path: _path,
      body: {_quoteReplies: value},
    ),
  );
}
