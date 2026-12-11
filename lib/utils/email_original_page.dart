// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// An image fetched for an email: its bytes and media type.
typedef FetchedImage = ({Uint8List bytes, String mimeType});

/// The page the email reader shows an email's original HTML in (see
/// `EmailOriginalReader`).
///
/// The web view never reaches the network. [wrap] puts a Content Security
/// Policy ([policy]) at the top of the page that allows no scripts, frames,
/// forms or remote loads of any kind, only inline styles and `data:`
/// images and fonts; the reader also turns JavaScript off. Remote images
/// stay out until the user taps Load images: Seam then fetches them itself
/// ([inlineImages]), with no cookies or referrer, and puts them into the
/// page as `data:` URLs. With nothing loaded over the network and no
/// script to run, the web view has no cookies or storage to keep.
abstract final class EmailOriginalPage {
  static const policy =
      "default-src 'none'; style-src 'unsafe-inline'; "
      'img-src data:; font-src data:; '
      "form-action 'none'; base-uri 'none'";

  /// The most images [inlineImages] fetches for one email, and the largest
  /// it takes.
  static const maxImages = 60;
  static const maxImageBytes = 8 * 1024 * 1024;

  /// [source] with [policy] and a mobile viewport added at the top, after
  /// its doctype if it has one, so the policy covers everything in it.
  static String wrap(String source) {
    const head =
        '<meta http-equiv="Content-Security-Policy" content="$policy">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">';
    final doctype = RegExp(
      r'^\uFEFF?\s*<!doctype[^>]*>',
      caseSensitive: false,
    ).firstMatch(source);
    if (doctype == null) return '$head$source';
    return '${doctype.group(0)}$head${source.substring(doctype.end)}';
  }

  /// The remote images of [source]: the `http`, `https` and protocol-
  /// relative `src` of its `img` elements, in order, each once.
  static List<Uri> remoteImages(String source) => _remoteImages(
    html.parse(source),
  ).map((img) => _remoteUri(img)!).toSet().toList();

  static Iterable<dom.Element> _remoteImages(dom.Document document) =>
      document.querySelectorAll('img').where((img) => _remoteUri(img) != null);

  static Uri? _remoteUri(dom.Element img) {
    final src = img.attributes['src']?.trim();
    if (src == null || src.isEmpty) return null;
    final uri = Uri.tryParse(src.startsWith('//') ? 'https:$src' : src);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme)) {
      return null;
    }
    return uri;
  }

  /// [source] with its remote images (see [remoteImages]) fetched by
  /// [fetch] and put in as `data:` URLs, at most [maxImages] of them and
  /// none over [maxImageBytes]. An image [fetch] returns null for, or that
  /// is not an image, stays as it was and so stays blocked. Also returns
  /// how many could not be loaded.
  static Future<(String, int)> inlineImages(
    String source,
    Future<FetchedImage?> Function(Uri uri) fetch,
  ) async {
    final document = html.parse(source);
    final images = _remoteImages(document).toList();
    final fetched = <Uri, Future<FetchedImage?>>{};
    var failed = 0;
    for (final img in images) {
      final uri = _remoteUri(img)!;
      if (!fetched.containsKey(uri) && fetched.length >= maxImages) {
        failed++;
        continue;
      }
      final image = await (fetched[uri] ??= _tryFetch(fetch, uri));
      if (image == null ||
          !image.mimeType.startsWith('image/') ||
          image.bytes.length > maxImageBytes) {
        failed++;
        continue;
      }
      img.attributes['src'] =
          'data:${image.mimeType};base64,${base64Encode(image.bytes)}';
      // A source set would name remote images again.
      img.attributes.remove('srcset');
    }
    return (document.outerHtml, failed);
  }

  /// [source] reduced for Seam's own HTML renderer, where there is no web
  /// view: the body alone, without styles, scripts or anything else it
  /// would show as text, and with its layout tables and boxes turned into
  /// paragraphs, so the text keeps its breaks.
  static String plain(String source) {
    final document = html.parse(source);
    for (final element in document.querySelectorAll(
      'head, style, script, noscript, template, title',
    )) {
      element.remove();
    }
    for (final element in document.querySelectorAll('div, tr').toList()) {
      final p = dom.Element.tag('p');
      p.nodes.addAll(element.nodes.toList());
      element.replaceWith(p);
    }
    for (final element
        in document
            .querySelectorAll(
              'table, thead, tbody, tfoot, td, th, center, section, article, '
              'header, footer, main, span',
            )
            .toList()
            .reversed) {
      final parent = element.parentNode!;
      for (final child in element.nodes.toList()) {
        parent.insertBefore(child, element);
      }
      element.remove();
    }
    return document.body?.innerHtml ?? '';
  }

  static Future<FetchedImage?> _tryFetch(
    Future<FetchedImage?> Function(Uri uri) fetch,
    Uri uri,
  ) async {
    try {
      return await fetch(uri);
    } catch (_) {
      return null;
    }
  }

  /// Whether a navigation to [url] is the reader's own page loading, as
  /// opposed to a link the user followed.
  static bool isPageItself(String url) =>
      url.startsWith('about:') || url.startsWith('data:');

  /// Whether a link to [url] opens outside the reader, in the browser or
  /// the app for its scheme. Anything else is not followed at all.
  static bool opensOutside(String url) => const {
    'http',
    'https',
    'mailto',
    'tel',
  }.contains(Uri.tryParse(url)?.scheme);
}
