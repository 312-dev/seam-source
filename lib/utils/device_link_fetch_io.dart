// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:fluffychat/utils/link_preview_html.dart';

/// Thrown when a link preview fetch is refused or gives up for good: a
/// scheme other than http(s), a host on the user's own network, too many
/// redirects, a body over the size limit, or the wrong content type.
/// Trying again changes nothing.
class LinkFetchRefused implements Exception {
  final String reason;
  const LinkFetchRefused(this.reason);

  @override
  String toString() => 'LinkFetchRefused: $reason';
}

/// Resolves a host name to its addresses.
typedef HostLookup = Future<List<InternetAddress>> Function(String host);

/// Fetches link previews from the device itself, as a browser opening the
/// link would: the page and its picture come from the site, not the
/// homeserver, so the site answers for the user's own country and
/// language.
///
/// Each request follows at most [maxRedirects] redirects, gives up after
/// [timeout] and reads at most [maxBytes]. No cookies are sent or kept.
/// Before connecting, and again for every redirect, the host is resolved
/// and refused when any of its addresses fails [allowAddress] (by default
/// [isPublicAddress]), so a link cannot reach the user's own network; the
/// connection then goes to the address that was checked, so a second DNS
/// answer cannot swap it for another. A page whose redirects end at a
/// consent or bot check page ([isInterstitial]) is refused.
class DeviceLinkFetcher {
  DeviceLinkFetcher({
    this.maxRedirects = 5,
    this.timeout = const Duration(seconds: 8),
    this.maxBytes = 2 * 1024 * 1024,
    HostLookup? lookup,
    bool Function(InternetAddress address)? allowAddress,
    this.acceptLanguage,
    this.securityContext,
  }) : _lookup = lookup ?? InternetAddress.lookup,
       _allowAddress = allowAddress ?? isPublicAddress;

  final int maxRedirects;
  final Duration timeout;
  final int maxBytes;
  final HostLookup _lookup;
  final bool Function(InternetAddress address) _allowAddress;

  /// The `Accept-Language` header; null for the device's locales.
  final String? acceptLanguage;

  /// The TLS trust to use; null for the system's. For tests.
  final SecurityContext? securityContext;

  /// The one iMessage's link previews send: Safari's, with the tokens of
  /// the Facebook and Twitter link preview crawlers. Sites fill their
  /// OpenGraph tags for the crawlers they recognize; Google Maps gives any
  /// other client, a browser's string included, the bare app shell, its
  /// tags empty.
  static const userAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_11_1) AppleWebKit/601.2.4 '
      '(KHTML, like Gecko) Version/9.0.1 Safari/601.2.4 '
      'facebookexternalhit/1.1 Facebot Twitterbot/1.0';

  /// The OpenGraph keys of the page at [url] (see [openGraphOfHtml]), with
  /// `og:url` the address the redirects ended at when the page names none.
  /// Throws when the page cannot be fetched, is not HTML, or the redirects
  /// end at an interstitial ([isInterstitial]).
  Future<Map<String, Object?>> openGraph(Uri url) async {
    final response = await _get(url, accept: 'text/html,application/xhtml+xml');
    if (isInterstitial(response.url)) {
      throw LinkFetchRefused('interstitial ${response.url.host}');
    }
    final type = response.contentType;
    if (type == null ||
        !{'text/html', 'application/xhtml+xml'}.contains(type.mimeType)) {
      throw LinkFetchRefused('not HTML: ${type?.mimeType}');
    }
    final html = _decode(response.body, type.charset);
    return {
      'og:url': response.url.toString(),
      ...openGraphOfHtml(html, response.url),
    };
  }

  /// Hosts that serve only a cookie consent page ("Before you continue to
  /// Google Search"), which Google sends a client without its consent
  /// cookie before the page it was asked for.
  static const _consentHosts = {'consent.google.com', 'consent.youtube.com'};

  /// A Google host on any country domain: `google.com`, `www.google.de`,
  /// `google.co.uk`, `www.google.com.au`.
  static final _googleHost = RegExp(r'(^|\.)google\.(com?\.)?[a-z]{2,3}$');

  /// Whether [url] is a page a site puts in front of the one asked for,
  /// rather than that page: Google's cookie consent page ([_consentHosts])
  /// or its bot check (`/sorry/` on a Google host), which it serves to the
  /// link preview crawlers [userAgent] names. A card made from one shows
  /// the interstitial's title and Google's logo, so such a page gives no
  /// preview.
  static bool isInterstitial(Uri url) {
    final host = url.host.toLowerCase();
    if (_consentHosts.contains(host)) return true;
    return _googleHost.hasMatch(host) && url.path.startsWith('/sorry/');
  }

  /// The bytes of the image at [url]. Throws when it cannot be fetched, is
  /// over [maxBytes] or is not an image.
  Future<Uint8List> image(Uri url) async {
    final response = await _get(url, accept: 'image/*', wholeBody: true);
    final type = response.contentType;
    if (type != null && type.primaryType != 'image') {
      throw LinkFetchRefused('not an image: ${type.mimeType}');
    }
    return response.body;
  }

  Future<_Response> _get(
    Uri url, {
    required String accept,
    bool wholeBody = false,
  }) => _follow(url, accept: accept, wholeBody: wholeBody).timeout(timeout);

  Future<_Response> _follow(
    Uri url, {
    required String accept,
    required bool wholeBody,
  }) async {
    var current = url;
    for (var hop = 0; ; hop++) {
      if (current.scheme != 'http' && current.scheme != 'https') {
        throw LinkFetchRefused('scheme ${current.scheme}');
      }
      if (current.host.isEmpty) throw const LinkFetchRefused('no host');
      final address = await _checkedAddress(current.host);
      final client = HttpClient(context: securityContext)
        ..userAgent = userAgent
        ..connectionTimeout = timeout
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (uri, _, _) => _connect(uri, address);
      try {
        final request = await client.getUrl(current);
        request
          ..followRedirects = false
          ..persistentConnection = false
          ..headers.set(HttpHeaders.acceptHeader, accept)
          ..headers.set(
            HttpHeaders.acceptLanguageHeader,
            acceptLanguage ?? deviceAcceptLanguage(),
          );
        final response = await request.close();
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          await response.drain<void>().catchError((_) {});
          if (location == null) throw const LinkFetchRefused('no Location');
          if (hop >= maxRedirects) {
            throw const LinkFetchRefused('too many redirects');
          }
          current = current.resolve(location);
          continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.drain<void>().catchError((_) {});
          throw LinkFetchRefused('status ${response.statusCode}');
        }
        final length = response.contentLength;
        if (wholeBody && length > maxBytes) {
          await response.drain<void>().catchError((_) {});
          throw LinkFetchRefused('$length bytes');
        }
        final body = await _read(response, wholeBody: wholeBody);
        return _Response(current, response.headers.contentType, body);
      } finally {
        client.close(force: true);
      }
    }
  }

  /// Reads at most [maxBytes] of [response]. A page longer than that is
  /// cut there, as its head comes first; an image is refused.
  Future<Uint8List> _read(
    HttpClientResponse response, {
    required bool wholeBody,
  }) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      final room = maxBytes - builder.length;
      if (chunk.length > room) {
        if (wholeBody) {
          throw LinkFetchRefused('over $maxBytes bytes');
        }
        builder.add(chunk.sublist(0, room));
        break;
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// The address [host] is reached at, once every address it resolves to
  /// is allowed.
  Future<InternetAddress> _checkedAddress(String host) async {
    final literal = InternetAddress.tryParse(
      host.startsWith('[') && host.endsWith(']')
          ? host.substring(1, host.length - 1)
          : host,
    );
    final addresses = literal != null ? [literal] : await _lookup(host);
    if (addresses.isEmpty) throw LinkFetchRefused('$host has no address');
    for (final address in addresses) {
      if (!_allowAddress(address)) {
        throw LinkFetchRefused('$host is on a private network');
      }
    }
    return addresses.first;
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri uri,
    InternetAddress address,
  ) async {
    final task = await Socket.startConnect(address, uri.port);
    if (uri.scheme != 'https') return task;
    return ConnectionTask.fromSocket(
      task.socket.then(
        (socket) => SecureSocket.secure(
          socket,
          host: uri.host,
          context: securityContext,
        ),
      ),
      task.cancel,
    );
  }

  static String _decode(Uint8List body, String? charset) {
    switch (charset?.toLowerCase()) {
      case 'iso-8859-1' || 'latin1' || 'windows-1252' || 'us-ascii':
        return latin1.decode(body, allowInvalid: true);
      default:
        return utf8.decode(body, allowMalformed: true);
    }
  }
}

class _Response {
  final Uri url;
  final ContentType? contentType;
  final Uint8List body;

  const _Response(this.url, this.contentType, this.body);
}

/// The device's languages as an `Accept-Language` header, most preferred
/// first: `en-US,en;q=0.9,de;q=0.8`.
String deviceAcceptLanguage([List<Locale>? locales]) {
  locales ??= PlatformDispatcher.instance.locales;
  final tags = <String>[];
  for (final locale in locales) {
    final tag = locale.toLanguageTag();
    if (tag == 'und') continue;
    if (!tags.contains(tag)) tags.add(tag);
    if (!tags.contains(locale.languageCode)) tags.add(locale.languageCode);
  }
  if (tags.isEmpty) return 'en';
  return [
    for (var i = 0; i < tags.length && i < 10; i++)
      i == 0 ? tags[i] : '${tags[i]};q=${(10 - i) / 10}',
  ].join(',');
}

/// Whether [address] is on the public internet: not loopback, private
/// (10/8, 172.16/12, 192.168/16, fc00::/7), link-local (169.254/16,
/// fe80::/10), carrier-grade NAT (100.64/10), unspecified, multicast or
/// broadcast. An IPv6 address that carries an IPv4 one (mapped
/// `::ffff:0:0/96`, or NAT64 `64:ff9b::/96`) is judged by that one.
bool isPublicAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (bytes.length == 4) return _isPublicV4(bytes);
  if (bytes.length != 16) return false;
  final mapped =
      bytes.sublist(0, 10).every((b) => b == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff;
  final nat64 =
      bytes[0] == 0x00 &&
      bytes[1] == 0x64 &&
      bytes[2] == 0xff &&
      bytes[3] == 0x9b &&
      bytes.sublist(4, 12).every((b) => b == 0);
  if (mapped || nat64) return _isPublicV4(bytes.sublist(12));
  // :: and ::1.
  if (bytes.sublist(0, 15).every((b) => b == 0)) return false;
  // fc00::/7 (unique local), fe80::/10 (link-local), ff00::/8 (multicast).
  if ((bytes[0] & 0xfe) == 0xfc) return false;
  if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return false;
  if (bytes[0] == 0xff) return false;
  return true;
}

bool _isPublicV4(List<int> b) {
  final a = b[0];
  if (a == 0 || a == 10 || a == 127) return false;
  if (a == 100 && (b[1] & 0xc0) == 64) return false;
  if (a == 169 && b[1] == 254) return false;
  if (a == 172 && (b[1] & 0xf0) == 16) return false;
  if (a == 192 && b[1] == 168) return false;
  if (a >= 224) return false;
  return true;
}
