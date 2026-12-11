// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/device_link_fetch.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// One link preview card's worth of OpenGraph data, from any source a
/// message can have: the `com.beeper.linkpreviews` list a bridge or Beeper
/// client puts in the event content, the page itself fetched by the device
/// ([fetchLinkPreview]), or on the web the homeserver's
/// `/_matrix/client/v1/media/preview_url`.
class LinkPreviewData {
  /// The link the card opens: `og:url`, else the URL found in the message.
  final Uri url;
  final String? title;
  final String? description;
  final String? siteName;

  /// The picture: an `mxc://` image, or for a page the device fetched an
  /// http(s) one, loaded from its site ([linkPreviewImage]). Null when
  /// there is none, when it is an encrypted file
  /// (`beeper:image:encryption`), which this card does not decrypt, or when
  /// it is an SVG, which Flutter cannot draw.
  final Uri? image;
  final int? imageWidth;
  final int? imageHeight;

  /// The image's MIME type (`og:image:type`), when the source gives it.
  final String? imageType;

  /// The image's size in bytes (`matrix:image:size`), when the source
  /// gives it.
  final int? imageSize;

  /// A video file the page offers (`og:video`), which the card plays in
  /// place: an MP4 or WebM at an http(s) address. Null when there is none,
  /// or when it is a player page or a stream rather than a file.
  final Uri? video;
  final int? videoWidth;
  final int? videoHeight;

  const LinkPreviewData({
    required this.url,
    this.title,
    this.description,
    this.siteName,
    this.image,
    this.imageWidth,
    this.imageHeight,
    this.imageType,
    this.imageSize,
    this.video,
    this.videoWidth,
    this.videoHeight,
  });

  /// Whether [image] is the site's icon rather than a picture of the page:
  /// an ICO file, one under 200 pixels each way, or, with no dimensions
  /// known, one under 8 KB. A homeserver falls back to the page's favicon
  /// when it has no `og:image`, and cannot thumbnail an ICO, so it sends no
  /// dimensions for one.
  bool get imageIsIcon {
    if (image == null) return false;
    if (_iconTypes.contains(imageType?.toLowerCase())) return true;
    final width = imageWidth;
    final height = imageHeight;
    if (width != null && height != null) return width < 200 && height < 200;
    final size = imageSize;
    return size != null && size < 8 * 1024;
  }

  static const _iconTypes = {
    'image/vnd.microsoft.icon',
    'image/x-icon',
    'image/ico',
    'image/icon',
  };

  /// Reads OpenGraph keys ([og]) for the link [fallbackUrl]. Returns null
  /// when there is nothing to show beyond the link itself. [webImages]
  /// takes an http(s) `og:image`, as a page the device fetched has;
  /// otherwise only an `mxc://` one is.
  static LinkPreviewData? fromOpenGraph(
    Map<String, Object?> og, {
    Uri? fallbackUrl,
    bool webImages = false,
  }) {
    String? text(String key) {
      final value = og[key];
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    int? number(String key) {
      final value = og[key];
      if (value is int) return value;
      if (value is String) return int.tryParse(value);
      return null;
    }

    final url =
        _httpUri(text('og:url')) ??
        _httpUri(text('matched_url')) ??
        fallbackUrl;
    if (url == null) return null;

    final imageUri = Uri.tryParse(text('og:image') ?? '');
    final imageType = text('og:image:type');
    final svg =
        (imageType?.toLowerCase().startsWith('image/svg') ?? false) ||
        (imageUri?.path.toLowerCase().endsWith('.svg') ?? false);
    final image =
        imageUri != null &&
            (imageUri.scheme == 'mxc' ||
                (webImages && _httpUri(imageUri.toString()) != null)) &&
            og['beeper:image:encryption'] == null &&
            !svg
        ? imageUri
        : null;

    final videoType = text('og:video:type')?.toLowerCase();
    Uri? video;
    for (final key in ['og:video:secure_url', 'og:video:url', 'og:video']) {
      final uri = _httpUri(text(key));
      if (uri != null && _isVideoFile(uri, videoType)) {
        video = uri;
        break;
      }
    }

    final title = text('og:title');
    final description = text('og:description');
    if (title == null && description == null && image == null) return null;

    return LinkPreviewData(
      url: url,
      title: title,
      description: description,
      siteName: text('og:site_name'),
      image: image,
      imageWidth: number('og:image:width'),
      imageHeight: number('og:image:height'),
      imageType: imageType,
      imageSize: number('matrix:image:size'),
      video: video,
      videoWidth: video == null ? null : number('og:video:width'),
      videoHeight: video == null ? null : number('og:video:height'),
    );
  }

  static const _videoTypes = {'video/mp4', 'video/webm'};

  /// Whether [uri] is a video file the app's player can open: by
  /// `og:video:type` when the page gives it, else by the file's extension.
  /// A player page (`text/html`, as YouTube's) or a stream is not.
  static bool _isVideoFile(Uri uri, String? type) {
    if (type != null) return _videoTypes.contains(type);
    final path = uri.path.toLowerCase();
    return path.endsWith('.mp4') || path.endsWith('.webm');
  }

  static Uri? _httpUri(String? value) {
    if (value == null) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority) return null;
    return uri.scheme == 'http' || uri.scheme == 'https' ? uri : null;
  }
}

/// The `com.beeper.linkpreviews` key bridges (mautrix-imessage, -gmessages,
/// -telegram and others) attach to messages with links.
const beeperLinkPreviewsKey = 'com.beeper.linkpreviews';

/// The previews the event itself carries, or null when it has no
/// `com.beeper.linkpreviews` key. An empty list means the sender attached
/// none on purpose (Beeper's convention for "previews off"), and callers
/// must not fetch one from the server either.
List<LinkPreviewData>? bridgeLinkPreviews(Event event) {
  final raw = event.content[beeperLinkPreviewsKey];
  if (raw is! List) return null;
  return [
    for (final entry in raw)
      if (entry is Map)
        ?LinkPreviewData.fromOpenGraph(Map<String, Object?>.from(entry)),
  ];
}

final _linkPattern = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);

/// A link as written in a message: its [text] and where it sits in the
/// text it was found in.
class LinkMatch {
  final String text;
  final Uri uri;
  final int start;
  final int end;

  const LinkMatch(this.text, this.uri, this.start, this.end);
}

/// The first http(s) link in [body], without the punctuation a sentence
/// puts after it.
LinkMatch? firstLinkMatchIn(String body) {
  for (final match in _linkPattern.allMatches(body)) {
    var link = match.group(0)!;
    while (link.isNotEmpty && '.,;:!?)]}'.contains(link[link.length - 1])) {
      // Keep a closing bracket that pairs with one inside the link, as in
      // Wikipedia's `..._(disambiguation)`.
      final last = link[link.length - 1];
      if (last == ')' &&
          '('.allMatches(link).length >= ')'.allMatches(link).length) {
        break;
      }
      link = link.substring(0, link.length - 1);
    }
    final uri = Uri.tryParse(link);
    if (uri != null && uri.host.isNotEmpty) {
      return LinkMatch(link, uri, match.start, match.start + link.length);
    }
  }
  return null;
}

/// The first http(s) link in [body], as [firstLinkMatchIn] finds it.
Uri? firstLinkIn(String body) => firstLinkMatchIn(body)?.uri;

/// The text of [event] that is its own: a reply's body without the message
/// it quotes, whose links are not this message's.
String ownTextOf(Event event) =>
    event.calcUnlocalizedBody(hideReply: event.inReplyToEventId() != null);

/// [text] without [link] when the link opens or ends it, as a message
/// whose link shows as a card says it: the words around the card. Empty
/// when the link is all there is. A link in the middle of a sentence stays
/// where it is, so the sentence still reads.
String textBesideCard(String text, LinkMatch link) {
  final before = text.substring(0, link.start).trim();
  final after = text.substring(link.end).trim();
  if (before.isEmpty) return after;
  if (after.isEmpty) return before;
  return text.trim();
}

/// [html] without the anchor for [link] when the anchor opens or ends it,
/// as [textBesideCard] does for plain text; null when the anchor is not
/// there, so the caller can fall back to the plain text.
String? htmlBesideCard(String html, LinkMatch link) {
  final escaped = RegExp.escape(link.text).replaceAll('&', '&(?:amp;)?');
  final anchor = RegExp(
    '<a\\s[^>]*href=["\']$escaped["\'][^>]*>.*?</a>',
    caseSensitive: false,
    dotAll: true,
  );
  final bare = RegExp(escaped);
  // A reply's quote of the message it answers is not this message's text.
  final trimmed = html
      .replaceFirst(
        RegExp(
          '^\\s*<mx-reply>.*?</mx-reply>',
          caseSensitive: false,
          dotAll: true,
        ),
        '',
      )
      .trim();
  for (final pattern in [anchor, bare]) {
    final match = pattern.firstMatch(trimmed);
    if (match == null) continue;
    final before = trimmed.substring(0, match.start).trim();
    final after = trimmed.substring(match.end).trim();
    if (before.isEmpty) return after;
    if (after.isEmpty) return before;
    return trimmed;
  }
  return null;
}

/// Whether to fetch a preview of a link in [event]. Fetching tells the
/// link's site (on the web, the homeserver, which fetches it there) that
/// the link reached this user: in an encrypted room that is only done when
/// [inEncryptedRooms] allows it.
bool shouldFetchLinkPreview(
  Event event, {
  required bool enabled,
  required bool inEncryptedRooms,
}) {
  if (!enabled) return false;
  if (event.redacted) return false;
  if (event.content.containsKey(beeperLinkPreviewsKey)) return false;
  if (event.room.encrypted && !inEncryptedRooms) return false;
  return true;
}

/// Whether previews come from the homeserver's preview_url rather than the
/// device. Only on the web, where the browser's CORS rules keep the app
/// from reading other sites. Tests set it (see flutter_test_config.dart).
@visibleForTesting
bool linkPreviewsFromHomeserver = kIsWeb;

/// What fetches pages and their pictures on the device. Tests replace it.
@visibleForTesting
DeviceLinkFetcher deviceLinkFetcher = DeviceLinkFetcher();

/// Answers for links already asked about, per account, so a scrolling
/// timeline fetches each URL once. A failed lookup is kept as null for the
/// session.
final _previews = <String, Future<LinkPreviewData?>>{};

/// The answers of [_previews] that have come, so a message scrolled back
/// to is laid out with its card from its first frame.
final _settledPreviews = <String, LinkPreviewData?>{};

String _previewKey(Client client, Uri url) => '${client.userID}|$url';

/// The preview of [url]: the page fetched by the device and its OpenGraph
/// tags read ([DeviceLinkFetcher.openGraph]), or on the web the
/// homeserver's preview. Null when there is none or the fetch fails (the
/// page unreachable or not HTML, Google's consent or bot check page in its
/// place ([DeviceLinkFetcher.isInterstitial]), no title, description or
/// picture, on the web preview_url disabled). Never throws.
Future<LinkPreviewData?> fetchLinkPreview(Client client, Uri url) {
  final key = _previewKey(client, url);
  return _previews.putIfAbsent(key, () async {
    LinkPreviewData? data;
    try {
      data = linkPreviewsFromHomeserver
          ? await _homeserverPreview(client, url)
          : LinkPreviewData.fromOpenGraph(
              await deviceLinkFetcher.openGraph(url),
              fallbackUrl: url,
              webImages: true,
            );
    } catch (e) {
      Logs().v('No link preview for $url', e);
    }
    _settledPreviews[key] = data;
    return data;
  });
}

Future<LinkPreviewData?> _homeserverPreview(Client client, Uri url) async {
  final preview = await client.getUrlPreview(url);
  // The SDK lifts these two keys out of the other properties.
  return LinkPreviewData.fromOpenGraph({
    ...preview.additionalProperties,
    if (preview.ogImage != null) 'og:image': preview.ogImage.toString(),
    if (preview.matrixImageSize != null)
      'matrix:image:size': preview.matrixImageSize,
  }, fallbackUrl: url);
}

/// What [fetchLinkPreview] answered for [url], if it has: `settled` is
/// false while the answer has not come or the link was never asked about.
({bool settled, LinkPreviewData? preview}) settledLinkPreview(
  Client client,
  Uri url,
) {
  final key = _previewKey(client, url);
  return (
    settled: _settledPreviews.containsKey(key),
    preview: _settledPreviews[key],
  );
}

/// The pictures of device-fetched previews (an http(s)
/// [LinkPreviewData.image]), the most recent [_imageCacheSize] kept so a
/// card scrolled back to does not fetch its picture again. A failed fetch
/// is not kept.
final _images = <Uri, Future<Uint8List>>{};
const _imageCacheSize = 64;

/// The bytes of the preview picture at [url], fetched from its site within
/// the device fetch's limits. Throws when it cannot be had
/// ([LinkFetchRefused] when trying again would not help).
Future<Uint8List> linkPreviewImage(Uri url) {
  final cached = _images.remove(url);
  if (cached != null) return _images[url] = cached;
  final future = deviceLinkFetcher.image(url);
  _images[url] = future;
  while (_images.length > _imageCacheSize) {
    _images.remove(_images.keys.first);
  }
  future.catchError((_) {
    if (identical(_images[url], future)) _images.remove(url);
    return Uint8List(0);
  });
  return future;
}

/// Forgets every cached preview and picture. For tests.
void clearLinkPreviewCache() {
  _previews.clear();
  _settledPreviews.clear();
  _images.clear();
}
