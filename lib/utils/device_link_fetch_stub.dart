// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:typed_data';

/// See device_link_fetch_io.dart. The web build cannot fetch other sites
/// (CORS), so it asks the homeserver for previews and never gets here.
class LinkFetchRefused implements Exception {
  final String reason;
  const LinkFetchRefused(this.reason);

  @override
  String toString() => 'LinkFetchRefused: $reason';
}

/// See device_link_fetch_io.dart; unsupported on the web.
class DeviceLinkFetcher {
  Future<Map<String, Object?>> openGraph(Uri url) =>
      throw UnsupportedError('No device link fetch on the web');

  Future<Uint8List> image(Uri url) =>
      throw UnsupportedError('No device link fetch on the web');
}
