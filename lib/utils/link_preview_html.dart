// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

/// The OpenGraph keys of the page [html], fetched from [pageUrl] (after its
/// redirects), in the shape `LinkPreviewData.fromOpenGraph` reads: what
/// Synapse's preview_url returns for the same page.
///
/// Each key comes from its `og:` meta tag, else its `twitter:` one, else
/// for the title `<title>` and for the description
/// `<meta name="description">`. With no `og:image` or `twitter:image`, the
/// page's largest declared touch icon or icon stands in, as Synapse falls
/// back to the favicon. Image addresses are resolved against the page's
/// `<base href>`, else [pageUrl].
Map<String, Object?> openGraphOfHtml(String html, Uri pageUrl) {
  final document = html_parser.parse(html);
  final meta = <String, String>{};
  for (final tag in document.getElementsByTagName('meta')) {
    final key = (tag.attributes['property'] ?? tag.attributes['name'])
        ?.trim()
        .toLowerCase();
    final content = tag.attributes['content']?.trim();
    if (key == null || content == null || content.isEmpty) continue;
    // The first of a repeated tag is the page's main one.
    meta.putIfAbsent(key, () => content);
  }

  final base = _baseOf(document, pageUrl);
  String? resolved(String? href) {
    if (href == null) return null;
    final uri = Uri.tryParse(href);
    if (uri == null) return null;
    final absolute = base.resolveUri(uri);
    return absolute.scheme == 'http' || absolute.scheme == 'https'
        ? absolute.toString()
        : null;
  }

  String? first(List<String> keys) {
    for (final key in keys) {
      final value = meta[key];
      if (value != null) return value;
    }
    return null;
  }

  final title =
      first(['og:title', 'twitter:title']) ??
      _text(document.querySelector('title')?.text);
  final description = first([
    'og:description',
    'twitter:description',
    'description',
  ]);

  final og = <String, Object?>{
    'og:title': ?title,
    'og:description': ?description,
    'og:site_name': ?first(['og:site_name']),
    'og:url': ?resolved(first(['og:url'])),
  };

  final image = resolved(
    first(['og:image:secure_url', 'og:image', 'og:image:url', 'twitter:image']),
  );
  if (image != null) {
    og['og:image'] = image;
    for (final key in ['og:image:type', 'og:image:width', 'og:image:height']) {
      final value = meta[key];
      if (value != null) og[key] = value;
    }
  } else {
    final icon = _iconOf(document);
    final href = resolved(icon?.href);
    if (icon != null && href != null) {
      og['og:image'] = href;
      if (icon.type != null) og['og:image:type'] = icon.type;
      if (icon.size != null) {
        og['og:image:width'] = icon.size;
        og['og:image:height'] = icon.size;
      }
    }
  }

  for (final key in [
    'og:video',
    'og:video:url',
    'og:video:secure_url',
    'og:video:type',
    'og:video:width',
    'og:video:height',
  ]) {
    final value = meta[key];
    if (value == null) continue;
    og[key] = key.endsWith('url') || key == 'og:video'
        ? resolved(value)
        : value;
  }
  og.removeWhere((_, value) => value == null);
  return og;
}

String? _text(String? value) {
  final trimmed = value?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

Uri _baseOf(Document document, Uri pageUrl) {
  final href = document.querySelector('base[href]')?.attributes['href'];
  final base = href == null ? null : Uri.tryParse(href);
  return base == null ? pageUrl : pageUrl.resolveUri(base);
}

/// The page's icon: its largest declared `apple-touch-icon`, else its
/// largest `icon`. [size] is the declared width, when the tag gives one.
({String href, String? type, int? size})? _iconOf(Document document) {
  ({String href, String? type, int? size})? best;
  var bestRank = -1;
  for (final link in document.getElementsByTagName('link')) {
    final rel = link.attributes['rel']?.toLowerCase().split(RegExp(r'\s+'));
    final href = link.attributes['href'];
    if (rel == null || href == null || href.isEmpty) continue;
    final touch =
        rel.contains('apple-touch-icon') ||
        rel.contains('apple-touch-icon-precomposed');
    if (!touch && !rel.contains('icon')) continue;
    final size = int.tryParse(
      RegExp(
            r'(\d+)x\d+',
          ).firstMatch(link.attributes['sizes'] ?? '')?.group(1) ??
          '',
    );
    var type = link.attributes['type']?.trim().toLowerCase();
    if (type == null && href.toLowerCase().split('?').first.endsWith('.ico')) {
      type = 'image/x-icon';
    }
    // Touch icons before plain ones, then the larger.
    final rank = (touch ? 100000 : 0) + (size ?? 0);
    if (rank > bestRank) {
      bestRank = rank;
      best = (href: href, type: type, size: size);
    }
  }
  return best;
}
