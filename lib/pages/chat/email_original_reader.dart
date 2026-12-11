// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/html_message.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/email_original.dart';
import 'package:fluffychat/utils/email_original_page.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// An email's original HTML, full screen: the subject and sender in the app
/// bar, and the email as its sender laid it out below.
///
/// Where the platform has a web view (Android, iOS, macOS) the email shows
/// in one with JavaScript off and the policy of [EmailOriginalPage], so it
/// loads nothing over the network. While it has remote images a banner says
/// they are blocked, and Load images fetches them ([EmailOriginalPage.inlineImages]).
/// Links open outside the reader, in the browser or the app for their
/// scheme. Where there is no web view (Windows) Seam's own HTML renderer
/// shows the email's text and links ([EmailOriginalPage.plain]), with no
/// remote images at all.
class EmailOriginalReader extends StatefulWidget {
  /// The email's original, a text/html file event (see [EmailOriginal]).
  final Event original;

  /// The email's text, which carries its subject when it starts a thread.
  final Event? text;

  /// Fetches a remote image for Load images; [fetchImage] by default.
  final Future<FetchedImage?> Function(Uri uri) fetch;

  /// Whether to show the email in a web view; by default, where the
  /// platform has one.
  final bool? useWebView;

  const EmailOriginalReader({
    required this.original,
    this.text,
    this.fetch = fetchImage,
    this.useWebView,
    super.key,
  });

  /// Opens [original] full screen over the app.
  static Future<void> open(
    BuildContext context, {
    required Event original,
    Event? text,
  }) => Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => EmailOriginalReader(original: original, text: text),
    ),
  );

  /// Fetches [uri] with a client of its own, so the request carries no
  /// cookies, credentials or referrer, and gives up after 20 seconds.
  static Future<FetchedImage?> fetchImage(Uri uri) async {
    final client = http.Client();
    try {
      final response = await client
          .get(uri)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final type = response.headers['content-type']?.split(';').first.trim();
      if (type == null) return null;
      return (bytes: response.bodyBytes, mimeType: type);
    } finally {
      client.close();
    }
  }

  @override
  State<EmailOriginalReader> createState() => _EmailOriginalReaderState();
}

class _EmailOriginalReaderState extends State<EmailOriginalReader> {
  /// The email's HTML as downloaded, and as shown (its images put in once
  /// the user loads them).
  String? _source;
  String? _shown;
  bool _failed = false;
  bool _hasRemoteImages = false;
  bool _loadingImages = false;
  WebViewController? _controller;

  bool get _webView => widget.useWebView ?? WebViewPlatform.instance != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final file = await widget.original.downloadAndDecryptAttachment();
      final source = utf8.decode(file.bytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _source = source;
        _hasRemoteImages =
            _webView && EmailOriginalPage.remoteImages(source).isNotEmpty;
      });
      _show(source);
    } catch (e, s) {
      Logs().w('Could not open the original email', e, s);
      if (mounted) setState(() => _failed = true);
    }
  }

  void _show(String source) {
    setState(() => _shown = source);
    if (!_webView) return;
    final controller = _controller ??= _newController();
    controller.loadHtmlString(EmailOriginalPage.wrap(source));
  }

  WebViewController _newController() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (EmailOriginalPage.isPageItself(request.url)) {
              return NavigationDecision.navigate;
            }
            if (request.isMainFrame &&
                EmailOriginalPage.opensOutside(request.url)) {
              UrlLauncher(context, request.url).launchUrl();
            }
            return NavigationDecision.prevent;
          },
        ),
      );
    final android = controller.platform;
    if (android is AndroidWebViewController) {
      // The page is a string; it has no business with the device's files.
      android.setAllowFileAccess(false);
    }
    return controller;
  }

  Future<void> _loadImages() async {
    final source = _source;
    if (source == null) return;
    setState(() => _loadingImages = true);
    final (page, failed) = await EmailOriginalPage.inlineImages(
      source,
      widget.fetch,
    );
    if (!mounted) return;
    setState(() {
      _loadingImages = false;
      _hasRemoteImages = false;
    });
    _show(page);
    if (failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.of(context).couldNotLoadImages)),
      );
    }
  }

  String get _subject {
    final subject = widget.text?.content
        .tryGet<String>(EmailOriginal.subjectKey)
        ?.trim();
    if (subject != null && subject.isNotEmpty) return subject;
    // The bridge names the file after the subject.
    final name = widget.original.body;
    return name.toLowerCase().endsWith('.html')
        ? name.substring(0, name.length - 5)
        : name;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = L10n.of(context);
    final original = widget.original;
    final sender = original.senderFromMemoryOrFallback.calcDisplayname(
      i18n: MatrixLocals(l10n),
    );
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.close,
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _subject,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              '$sender, ${original.originServerTs.localizedDetailedTime(context)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_hasRemoteImages)
            MaterialBanner(
              leading: Icon(
                Icons.image_not_supported_outlined,
                color: colors.onSurfaceVariant,
              ),
              content: Text(l10n.remoteImagesBlocked),
              actions: [
                TextButton(
                  key: const ValueKey('email_original_load_images'),
                  onPressed: _loadingImages ? null : _loadImages,
                  child: Text(l10n.loadImages),
                ),
              ],
            ),
          if (_loadingImages) const LinearProgressIndicator(),
          Expanded(
            child: _failed
                ? Center(child: Text(l10n.couldNotOpenOriginalEmail))
                : shown == null
                ? const Center(child: CircularProgressIndicator.adaptive())
                : _webView
                ? WebViewWidget(controller: _controller!)
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: HtmlMessage(
                      html: EmailOriginalPage.plain(shown),
                      room: original.room,
                      textColor: colors.onSurface,
                      fontSize: AppConfig.messageFontSize,
                      linkStyle: TextStyle(
                        color: colors.primary,
                        fontSize: AppConfig.messageFontSize,
                        decoration: TextDecoration.underline,
                        decorationColor: colors.primary,
                      ),
                      onOpen: (link) =>
                          UrlLauncher(context, link.url).launchUrl(),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
