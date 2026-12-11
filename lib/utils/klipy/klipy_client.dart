// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';
import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/staged_media.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';

/// Where the GIF picker's KLIPY requests go, set when the app is built:
///
/// * `--dart-define=SEAM_KLIPY_APP_KEY=<key>`: the app key from KLIPY's
///   Partner Panel. Requests go to [defaultBaseUrl], or to
///   `SEAM_KLIPY_BASE_URL` when that is set too, with the key as the path
///   segment KLIPY's API puts after `api/v1`.
/// * `--dart-define=SEAM_KLIPY_BASE_URL=<url>` alone: a server that fronts
///   KLIPY and adds the key itself, so the build holds none. It answers
///   KLIPY's paths below the URL (`<url>/gifs/search` and so on).
///
/// With neither, [root] is null and the add button offers no GIFs.
abstract final class KlipyConfig {
  static const String defaultBaseUrl = 'https://api.klipy.com/api/v1';

  static const String _appKey = String.fromEnvironment('SEAM_KLIPY_APP_KEY');
  static const String _baseUrl = String.fromEnvironment('SEAM_KLIPY_BASE_URL');

  /// The URL KLIPY's paths go under, or null when the build has none.
  static Uri? get root => rootFor(appKey: _appKey, baseUrl: _baseUrl);

  /// The URL KLIPY's paths go under for an [appKey] and a [baseUrl], either
  /// of which may be empty (see [KlipyConfig]).
  static Uri? rootFor({required String appKey, required String baseUrl}) {
    final base = baseUrl.trim();
    final key = appKey.trim();
    if (key.isEmpty && base.isEmpty) return null;
    final uri = Uri.tryParse(base.isEmpty ? defaultBaseUrl : base);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final segments = [
      for (final segment in uri.pathSegments)
        if (segment.isNotEmpty) segment,
      if (key.isNotEmpty) key,
    ];
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      pathSegments: segments,
    );
  }
}

/// A request to KLIPY that failed: a status other than 200, an answer with
/// `result` false (KLIPY's `errors.message`, when it sends one), an answer
/// that is not KLIPY's JSON, or no answer in [KlipyClient.timeout].
class KlipyException implements Exception {
  final String message;

  /// The HTTP status, when there was an answer.
  final int? statusCode;

  const KlipyException(this.message, {this.statusCode});

  @override
  String toString() => statusCode == null
      ? 'KlipyException: $message'
      : 'KlipyException ($statusCode): $message';
}

/// One rendition of a GIF: a file in one size and format.
class KlipyMedia {
  final Uri url;
  final int width;
  final int height;

  /// In bytes, as KLIPY reports it; 0 when it does not.
  final int size;

  const KlipyMedia({
    required this.url,
    required this.width,
    required this.height,
    this.size = 0,
  });

  static KlipyMedia? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = Uri.tryParse(json['url'] as String? ?? '');
    final width = (json['width'] as num?)?.toInt() ?? 0;
    final height = (json['height'] as num?)?.toInt() ?? 0;
    if (url == null || !url.hasScheme || width <= 0 || height <= 0) {
      return null;
    }
    return KlipyMedia(
      url: url,
      width: width,
      height: height,
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A GIF in KLIPY's results: what the picker's grid shows ([preview]) and
/// what is sent ([send]).
class KlipyGif {
  final String slug;
  final String title;

  /// Shown in the grid: the small rendition (KLIPY's `sm`, 220 px across,
  /// about a grid tile at two device pixels per point), as WebP where KLIPY
  /// has it, which is a quarter of the GIF's size.
  final KlipyMedia preview;

  /// Sent: the medium GIF (KLIPY's `md`, about 500 px across), else the
  /// large or the small one. A GIF, not KLIPY's MP4, because Matrix clients
  /// and the bridges show an `m.image` GIF as a looping picture, while an
  /// MP4 would arrive as a video to play.
  final KlipyMedia send;

  /// KLIPY's blurred stand-in, a `data:` JPEG, shown while [preview] loads.
  final Uri? blurPreview;

  const KlipyGif({
    required this.slug,
    required this.title,
    required this.preview,
    required this.send,
    this.blurPreview,
  });

  /// Width over height, from the [preview].
  double get aspectRatio => preview.width / preview.height;

  /// The GIF in an item of KLIPY's `data`, or null when the item is not a
  /// GIF (KLIPY marks ads with another `type`) or has no GIF file to send.
  static KlipyGif? fromJson(Object? json) {
    if (json is! Map) return null;
    final type = json['type'];
    if (type != null && type != 'gif') return null;
    final files = json['file'];
    if (files is! Map) return null;
    KlipyMedia? pick(String size, String format) {
      final rendition = files[size];
      return rendition is Map ? KlipyMedia.fromJson(rendition[format]) : null;
    }

    final send = pick('md', 'gif') ?? pick('hd', 'gif') ?? pick('sm', 'gif');
    final preview =
        pick('sm', 'webp') ??
        pick('sm', 'gif') ??
        pick('xs', 'gif') ??
        pick('md', 'webp') ??
        send;
    if (send == null || preview == null) return null;
    final slug = json['slug'] as String? ?? '${json['id'] ?? ''}';
    final blur = json['blur_preview'];
    return KlipyGif(
      slug: slug,
      title: json['title'] as String? ?? '',
      preview: preview,
      send: send,
      blurPreview: blur is String && blur.startsWith('data:')
          ? Uri.tryParse(blur)
          : null,
    );
  }
}

/// One page of Trending or of a search.
class KlipyPage {
  final List<KlipyGif> gifs;
  final int page;
  final bool hasNext;

  const KlipyPage({
    required this.gifs,
    required this.page,
    required this.hasNext,
  });
}

/// One of KLIPY's categories: its [name] for a chip, and the [query] that
/// searches it.
class KlipyCategory {
  final String name;
  final String query;

  const KlipyCategory({required this.name, required this.query});
}

/// KLIPY's GIF API (docs.klipy.com/gifs-api): Trending, search, categories
/// and search suggestions, and the download of a GIF to send. Every request
/// goes from the device, as KLIPY's integration requirements ask, to
/// [root] (see [KlipyConfig]).
///
/// No `customer_id` is sent: KLIPY uses it only for recents and
/// personalisation, which the picker does not offer.
class KlipyClient {
  final Uri root;
  final http.Client _http;

  /// The country KLIPY localises results for (ISO 3166 alpha-2), or null to
  /// leave it to KLIPY. [shared] gives the device's.
  final String? country;

  KlipyClient({required this.root, http.Client? httpClient, this.country})
    : _http = httpClient ?? http.Client();

  /// GIFs a page; KLIPY takes 8 to 50.
  static const int perPage = 24;

  /// Search suggestions asked for at a time.
  static const int suggestionLimit = 8;

  /// How long a request waits for KLIPY.
  static const Duration timeout = Duration(seconds: 15);

  /// The safety level KLIPY filters results at: `medium`, of `off`, `low`,
  /// `medium` and `high`.
  static const String contentFilter = 'medium';

  /// Tests set this to stand in for the client [shared] makes.
  @visibleForTesting
  static KlipyClient? debugShared;

  static KlipyClient? _shared;

  /// The client for the build's [KlipyConfig], or null when it has none.
  static KlipyClient? get shared {
    if (debugShared != null) return debugShared;
    final root = KlipyConfig.root;
    if (root == null) return null;
    return _shared ??= KlipyClient(root: root, country: _deviceCountry());
  }

  static String? _deviceCountry() {
    final country = PlatformDispatcher.instance.locale.countryCode;
    return country == null || country.isEmpty ? null : country.toLowerCase();
  }

  Uri _uri(List<String> path, [Map<String, String> query = const {}]) =>
      root.replace(
        pathSegments: [
          ...root.pathSegments.where((s) => s.isNotEmpty),
          ...path,
        ],
        queryParameters: {...query, 'locale': ?country},
      );

  Future<Object?> _get(Uri uri) async {
    final http.Response response;
    try {
      response = await _http.get(uri).timeout(timeout);
    } on TimeoutException {
      throw const KlipyException('KLIPY did not answer in time');
    } on Exception catch (e) {
      throw KlipyException('Unable to reach KLIPY: $e');
    }
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    if (body is Map && body['result'] == false) {
      throw KlipyException(
        _errorMessage(body) ?? 'KLIPY refused the request',
        statusCode: response.statusCode,
      );
    }
    if (response.statusCode != 200) {
      throw KlipyException(
        'KLIPY answered ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    if (body is! Map || body['result'] != true) {
      throw const KlipyException('KLIPY sent an answer it could not read');
    }
    return body['data'];
  }

  static String? _errorMessage(Map body) {
    final errors = body['errors'];
    if (errors is! Map) return null;
    final message = errors['message'];
    if (message is List && message.isNotEmpty) return message.join(' ');
    if (message is String) return message;
    return null;
  }

  KlipyPage _page(Object? data, int asked) {
    if (data is! Map || data['data'] is! List) {
      throw const KlipyException('KLIPY sent an answer it could not read');
    }
    return KlipyPage(
      gifs: [for (final item in data['data'] as List) ?KlipyGif.fromJson(item)],
      page: (data['current_page'] as num?)?.toInt() ?? asked,
      hasNext: data['has_next'] == true,
    );
  }

  Map<String, String> _paging(int page) => {
    'page': '$page',
    'per_page': '$perPage',
    'content_filter': contentFilter,
    'format_filter': 'gif,webp',
  };

  /// A page of KLIPY's Trending GIFs, from 1.
  Future<KlipyPage> trending({int page = 1}) async =>
      _page(await _get(_uri(['gifs', 'trending'], _paging(page))), page);

  /// A page of the GIFs KLIPY finds for [query], from 1.
  Future<KlipyPage> search(String query, {int page = 1}) async => _page(
    await _get(_uri(['gifs', 'search'], {'q': query, ..._paging(page)})),
    page,
  );

  /// KLIPY's GIF categories, in its order.
  Future<List<KlipyCategory>> categories() async {
    final data = await _get(_uri(['gifs', 'categories']));
    final list = data is Map ? data['categories'] : null;
    if (list is! List) {
      throw const KlipyException('KLIPY sent an answer it could not read');
    }
    return [
      for (final item in list)
        if (item is Map && item['category'] is String)
          KlipyCategory(
            name: item['category'] as String,
            query: item['query'] as String? ?? item['category'] as String,
          ),
    ];
  }

  /// Searches like [query], most likely to be shared first.
  Future<List<String>> suggestions(String query) async {
    final data = await _get(
      _uri(['search-suggestions', query], {'limit': '$suggestionLimit'}),
    );
    if (data is! List) {
      throw const KlipyException('KLIPY sent an answer it could not read');
    }
    return [
      for (final term in data)
        if (term is String && term.trim().isNotEmpty) term,
    ];
  }

  /// [gif]'s [KlipyGif.send] file, to stage in the composer and upload to
  /// the homeserver like any picked GIF. It is keyed by its bytes, so a
  /// draft holds it once. Throws a [KlipyException] when it cannot be
  /// fetched or is not a GIF.
  Future<XFile> download(KlipyGif gif) async {
    final url = gif.send.url;
    final http.Response response;
    try {
      response = await _http.get(url).timeout(timeout);
    } on TimeoutException {
      throw const KlipyException('The GIF did not download in time');
    } on Exception catch (e) {
      throw KlipyException('Unable to download the GIF: $e');
    }
    if (response.statusCode != 200) {
      throw KlipyException(
        'The GIF did not download: ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    final bytes = response.bodyBytes;
    if (lookupMimeType('', headerBytes: bytes) != 'image/gif') {
      throw const KlipyException('KLIPY sent a file that is not a GIF');
    }
    final slug = gif.slug.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final name = '${slug.isEmpty ? 'klipy' : slug}.gif';
    // Native XFiles take their name from the path; the bytes stay in memory.
    return keyedByBytes(
      XFile.fromData(bytes, mimeType: 'image/gif', name: name, path: name),
      bytes,
    );
  }
}
