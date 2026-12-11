// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// A link a card can play in place (YouTube, Vimeo, Spotify, Apple Music,
/// or a page's own video file): the provider's embed page for it, or the
/// file, and the shape of the player.
///
/// Nothing here touches the network. The card shows the homeserver's
/// thumbnail and title until its play button is tapped, and only then does
/// [InlineEmbedPlayer] load [embedUrl], so the provider learns of the link
/// only when the user asks to play it.
class InlineEmbed {
  /// The provider: `youtube`, `vimeo`, `spotify` or `applemusic`, or
  /// `video` for a page's video file ([isFile]).
  final String provider;

  /// The provider's ID of the video or track.
  final String id;

  /// The link the message has, which the player opens in the browser when
  /// it cannot start. Null for a video file, whose page the card opens.
  final Uri? link;

  /// The page the player loads, or the video file.
  final Uri embedUrl;

  /// The player's width over its height, for a video.
  final double? aspectRatio;

  /// The player's height, for an audio player, which is a strip of the
  /// provider's compact height across the card rather than a video frame.
  final double? height;

  /// Whether the player is an audio strip of [height].
  bool get isStrip => height != null;

  /// Whether [embedUrl] is a video file (`og:video`), which the app's own
  /// video player plays, rather than a provider's page.
  bool get isFile => provider == 'video';

  /// Whether the player can be paused from outside; one that cannot is
  /// unloaded instead.
  bool get canPause => pauseScript != null || isFile;

  /// JavaScript, run in the page holding the player's iframe, that pauses
  /// it. Null for a player with no way to be paused from outside (Apple
  /// Music), which the card unloads instead.
  final String? pauseScript;

  const InlineEmbed({
    required this.provider,
    required this.id,
    required this.embedUrl,
    required this.pauseScript,
    this.link,
    this.aspectRatio,
    this.height,
  }) : assert((aspectRatio == null) != (height == null));

  /// The video file a page offers ([file], from `og:video`) of [width] by
  /// [height] when the page says, else 16:9.
  factory InlineEmbed.videoFile(Uri file, {int? width, int? height}) =>
      InlineEmbed(
        provider: 'video',
        id: file.toString(),
        embedUrl: file,
        aspectRatio: width != null && height != null && width > 0 && height > 0
            ? (width / height).clamp(0.5, 2.5)
            : 16 / 9,
        pauseScript: null,
      );

  /// This embed with the provider's full-screen button turned off, for a
  /// web view that cannot go full screen: YouTube's `fs=0`, and Vimeo's
  /// `fullscreen=0`, which Vimeo honours only for videos of paid accounts.
  /// Other providers have no such button and are returned as they are.
  InlineEmbed get withoutFullScreenButton {
    final off = switch (provider) {
      'youtube' => const {'fs': '0'},
      'vimeo' => const {'fullscreen': '0'},
      _ => null,
    };
    if (off == null) return this;
    return InlineEmbed(
      provider: provider,
      id: id,
      link: link,
      embedUrl: embedUrl.replace(
        queryParameters: {...embedUrl.queryParameters, ...off},
      ),
      pauseScript: pauseScript,
      aspectRatio: aspectRatio,
      height: height,
    );
  }

  /// The embed for [link], or null when no provider plays it inline.
  static InlineEmbed? of(Uri link) {
    if (link.scheme != 'https' && link.scheme != 'http') return null;
    final found =
        _youTube(link) ?? _vimeo(link) ?? _spotify(link) ?? _appleMusic(link);
    if (found == null) return null;
    return InlineEmbed(
      provider: found.provider,
      id: found.id,
      embedUrl: found.embedUrl,
      pauseScript: found.pauseScript,
      link: link,
      aspectRatio: found.aspectRatio,
      height: found.height,
    );
  }

  static final _youTubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// A YouTube video: `youtube.com/watch?v=`, `youtu.be/`, `/shorts/` and
  /// `/live/` links, in the privacy-enhanced player (youtube-nocookie.com),
  /// which sets no cookies until the video plays. A `t` or `start` in the
  /// link becomes the second it starts at.
  static InlineEmbed? _youTube(Uri link) {
    final host = link.host.toLowerCase();
    final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    String? id;
    if (host == 'youtu.be' && segments.length == 1) {
      id = segments.single;
    } else if (const {
      'youtube.com',
      'www.youtube.com',
      'm.youtube.com',
      'music.youtube.com',
    }.contains(host)) {
      if (segments.length == 1 && segments.single == 'watch') {
        id = link.queryParameters['v'];
      } else if (segments.length == 2 &&
          const {'shorts', 'live'}.contains(segments.first)) {
        id = segments.last;
      }
    }
    if (id == null || !_youTubeId.hasMatch(id)) return null;
    final start = _seconds(
      link.queryParameters['t'] ?? link.queryParameters['start'],
    );
    return InlineEmbed(
      provider: 'youtube',
      id: id,
      embedUrl: Uri.https('www.youtube-nocookie.com', '/embed/$id', {
        'autoplay': '1',
        'playsinline': '1',
        'rel': '0',
        // Lets [pauseScript] reach the player.
        'enablejsapi': '1',
        'origin': InlineEmbedPlayer.origin,
        if (start != null && start > 0) 'start': '$start',
      }),
      aspectRatio: 16 / 9,
      pauseScript: _postToFrame(
        '{"event":"command","func":"pauseVideo","args":""}',
      ),
    );
  }

  static final _digits = RegExp(r'^\d+$');

  /// A Vimeo video: `vimeo.com/<id>`, an unlisted one's
  /// `vimeo.com/<id>/<hash>`, or `player.vimeo.com/video/<id>`, in Vimeo's
  /// player with Do Not Track on (`dnt=1`), which keeps it from tracking
  /// the session.
  static InlineEmbed? _vimeo(Uri link) {
    final host = link.host.toLowerCase();
    final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    String? id;
    String? hash;
    if ((host == 'vimeo.com' || host == 'www.vimeo.com') &&
        segments.isNotEmpty &&
        segments.length <= 2 &&
        _digits.hasMatch(segments.first)) {
      id = segments.first;
      if (segments.length == 2) {
        if (!RegExp(r'^[0-9a-f]+$').hasMatch(segments.last)) return null;
        hash = segments.last;
      }
    } else if (host == 'player.vimeo.com' &&
        segments.length == 2 &&
        segments.first == 'video' &&
        _digits.hasMatch(segments.last)) {
      id = segments.last;
      hash = link.queryParameters['h'];
    }
    if (id == null) return null;
    return InlineEmbed(
      provider: 'vimeo',
      id: id,
      embedUrl: Uri.https('player.vimeo.com', '/video/$id', {
        'h': ?hash,
        'dnt': '1',
        'autoplay': '1',
        'playsinline': '1',
      }),
      aspectRatio: 16 / 9,
      pauseScript: _postToFrame('{"method":"pause"}'),
    );
  }

  static const _spotifyKinds = {'track', 'album', 'playlist', 'episode'};
  static final _spotifyId = RegExp(r'^[A-Za-z0-9]{22}$');

  /// A Spotify track, album, playlist or podcast episode on
  /// `open.spotify.com` (with or without an `intl-xx` language prefix), in
  /// Spotify's compact embed player, 152 pixels high. It plays a preview,
  /// or the whole thing for a listener signed in to Spotify in the web
  /// view.
  static InlineEmbed? _spotify(Uri link) {
    if (link.host.toLowerCase() != 'open.spotify.com') return null;
    var segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty && segments.first.startsWith('intl-')) {
      segments = segments.sublist(1);
    }
    if (segments.length != 2 ||
        !_spotifyKinds.contains(segments.first) ||
        !_spotifyId.hasMatch(segments.last)) {
      return null;
    }
    final [kind, id] = segments;
    return InlineEmbed(
      provider: 'spotify',
      id: id,
      embedUrl: Uri.https('open.spotify.com', '/embed/$kind/$id'),
      height: 152,
      // The embed's own message for pausing, as Spotify's iFrame API sends
      // it.
      pauseScript:
          "document.querySelector('iframe')?.contentWindow"
          "?.postMessage({command: 'pause'}, '*');",
    );
  }

  static const _appleMusicKinds = {'album', 'playlist', 'song'};

  /// An Apple Music album, playlist or song on `music.apple.com`
  /// (`/<country>/<kind>/<name>/<id>`, an album's track picked with `?i=`),
  /// in Apple's embed player at its compact height, 175 pixels. It plays
  /// previews, or whole songs for a listener signed in to Apple Music in
  /// the web view.
  static InlineEmbed? _appleMusic(Uri link) {
    if (link.host.toLowerCase() != 'music.apple.com') return null;
    final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length < 3 ||
        segments.length > 4 ||
        segments.first.length != 2 ||
        !_appleMusicKinds.contains(segments[1])) {
      return null;
    }
    final track = link.queryParameters['i'];
    return InlineEmbed(
      provider: 'applemusic',
      id: track ?? segments.last,
      embedUrl: Uri.https('embed.music.apple.com', segments.join('/'), {
        'i': ?track,
      }),
      height: 175,
      pauseScript: null,
    );
  }

  /// Seconds from a YouTube time: `90`, `90s` or `1h2m3s`.
  static int? _seconds(String? value) {
    if (value == null) return null;
    final plain = int.tryParse(value);
    if (plain != null) return plain;
    final match = RegExp(
      r'^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$',
    ).firstMatch(value);
    if (match == null || match.group(0)!.isEmpty) return null;
    int part(int group) => int.tryParse(match.group(group) ?? '') ?? 0;
    return part(1) * 3600 + part(2) * 60 + part(3);
  }

  /// A script that posts [message] to the player's iframe.
  static String _postToFrame(String message) =>
      "document.querySelector('iframe')?.contentWindow"
      '?.postMessage(${jsonEncode(message)}, "*");';
}

/// Lets a card pause the player it shows, as when the player scrolls out of
/// view.
class InlineEmbedHandle {
  Future<void> Function()? _pause;

  /// Called by the player once it can be paused.
  void attach(Future<void> Function() pause) => _pause = pause;

  void detach() => _pause = null;

  Future<void> pause() async => _pause?.call();
}

typedef InlineEmbedPlayerBuilder =
    Widget Function(
      BuildContext context,
      InlineEmbed embed,
      InlineEmbedHandle handle,
    );

/// The player a card shows in place of its picture once its play button is
/// tapped: the provider's embed page in a system web view
/// (webview_flutter), which has one on Android, iOS and macOS. Elsewhere
/// ([supported] false) the card opens the link in the browser instead.
///
/// The player's own full-screen button works on each: Android hands over
/// the video view, which the app shows on a route of its own; iOS plays
/// the video full screen in the system player; macOS turns on WebKit's
/// element full screen for the web view before the page loads, and WebKit
/// shows the player in a full-screen window. Where macOS cannot (before
/// 12.3, or when the runner refuses), the player loads without its
/// full-screen button ([InlineEmbed.withoutFullScreenButton]).
class InlineEmbedPlayer {
  /// The origin the embed pages are loaded from. YouTube's player refuses
  /// to play in a page that sends no referrer.
  static const String origin = 'https://312.dev';

  /// Overrides [supported] in tests.
  @visibleForTesting
  static bool? debugSupported;

  /// Builds a stand-in player in tests, which have no web view.
  @visibleForTesting
  static InlineEmbedPlayerBuilder? debugBuilder;

  /// Stands in for the WKWebView identifier in tests, whose web views are
  /// fakes without one.
  @visibleForTesting
  static int? Function(WebViewController controller)? debugWebViewIdentifier;

  /// Whether a card plays [embed] in place on this platform: a provider's
  /// page where there is a web view, a video file wherever the app plays
  /// videos (all but Linux).
  static bool supportedFor(InlineEmbed embed) =>
      debugSupported ??
      (embed.isFile
          ? PlatformInfos.supportsVideoPlayer
          : !kIsWeb &&
                (PlatformInfos.isAndroid ||
                    PlatformInfos.isIOS ||
                    PlatformInfos.isMacOS));

  static Widget build(
    BuildContext context,
    InlineEmbed embed,
    InlineEmbedHandle handle,
  ) =>
      debugBuilder?.call(context, embed, handle) ??
      (embed.isFile
          ? _FileVideo(embed: embed, handle: handle)
          : _WebViewEmbed(embed: embed, handle: handle));
}

class _WebViewEmbed extends StatefulWidget {
  final InlineEmbed embed;
  final InlineEmbedHandle handle;

  const _WebViewEmbed({required this.embed, required this.handle});

  @override
  State<_WebViewEmbed> createState() => _WebViewEmbedState();
}

class _WebViewEmbedState extends State<_WebViewEmbed> {
  WebViewController? _controller;
  bool _fullScreen = false;

  /// Whether the web view could not be set up: a platform call threw at
  /// once (an unimplemented one) or later (one the native side refused).
  /// The player then offers the link in the browser instead.
  bool _failed = false;
  bool _starting = true;

  void _fail(Object error, [StackTrace? stackTrace]) {
    Logs().w(
      'The ${widget.embed.provider} player could not start',
      error,
      stackTrace,
    );
    widget.handle.detach();
    if (_failed || !mounted) return;
    if (_starting) {
      _failed = true;
    } else {
      setState(() => _failed = true);
    }
  }

  /// Makes a platform call whose failure, at once or later, ends in
  /// [_fail].
  void _call(Future<void> Function() call) {
    try {
      call().catchError(_fail);
    } catch (e, s) {
      _fail(e, s);
    }
  }

  @override
  void initState() {
    super.initState();
    try {
      _setUp();
    } catch (e, s) {
      _fail(e, s);
    }
    _starting = false;
  }

  void _setUp() {
    final platform = WebViewPlatform.instance;
    final params = platform is WebKitWebViewPlatform
        // Plays in the bubble on an iPhone, which otherwise takes every
        // video full screen, and starts without a second tap. macOS
        // ignores the inline setting.
        ? WebKitWebViewControllerCreationParams(
            allowsInlineMediaPlayback: true,
            mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
          )
        : const PlatformWebViewControllerCreationParams();
    final controller = _controller =
        WebViewController.fromPlatformCreationParams(params);
    _call(() => controller.setJavaScriptMode(JavaScriptMode.unrestricted));
    // macOS's web view has no background colour or opacity to set
    // (webview_flutter_wkwebview throws for both); the black there is the
    // box behind it in [build].
    if (!PlatformInfos.isMacOS) {
      _call(() => controller.setBackgroundColor(Colors.black));
    }
    _call(
      () => controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            // The player's own frame may go where it likes; a link in it
            // that would take over the whole page (the provider's logo, a
            // title) opens in the browser.
            if (!request.isMainFrame ||
                request.url == 'about:blank' ||
                request.url.startsWith(InlineEmbedPlayer.origin)) {
              return NavigationDecision.navigate;
            }
            UrlLauncher(context, request.url).launchUrl();
            return NavigationDecision.prevent;
          },
        ),
      ),
    );
    final android = controller.platform;
    if (android is AndroidWebViewController) {
      _call(() => android.setMediaPlaybackRequiresUserGesture(false));
      // The player's full-screen button hands over its video view, which
      // is shown on a route of its own until the player takes it back.
      _call(
        () => android.setCustomWidgetCallbacks(
          onShowCustomWidget: _showFullScreen,
          onHideCustomWidget: _hideFullScreen,
        ),
      );
    }
    Future<void> load({required bool fullScreen}) => controller.loadHtmlString(
      _page(fullScreen ? widget.embed : widget.embed.withoutFullScreenButton),
      baseUrl: InlineEmbedPlayer.origin,
    );
    if (PlatformInfos.isMacOS) {
      // The page must load after element full screen is on, as WebKit
      // gives a page its Fullscreen API (or none) when the page starts. A
      // web view that cannot have it loads the player without its
      // full-screen button, which would do nothing.
      final id = _webViewIdentifier(controller);
      _call(() async {
        final fullScreen = id != null && await _enableElementFullScreen(id);
        await load(fullScreen: fullScreen);
      });
    } else {
      // Android shows the player's full-screen view on a route of its own
      // (below), and iOS plays the video full screen in the system player.
      _call(() => load(fullScreen: true));
    }
    final pauseScript = widget.embed.pauseScript;
    if (pauseScript != null && !_failed) {
      widget.handle.attach(
        () => controller
            .runJavaScript(pauseScript)
            .catchError((Object e) => Logs().v('Could not pause', e)),
      );
    }
  }

  static const _fullScreenChannel = MethodChannel(
    'chat.fluffy.fluffychat/web_view_full_screen',
  );

  static int? _webViewIdentifier(WebViewController controller) {
    final debug = InlineEmbedPlayer.debugWebViewIdentifier;
    if (debug != null) return debug(controller);
    final platform = controller.platform;
    return platform is WebKitWebViewController
        ? platform.webViewIdentifier
        : null;
  }

  /// Turns on WebKit's element full screen for the web view
  /// (macos/Runner/WebViewFullScreenChannel.swift), which is off by default
  /// and leaves a page without the Fullscreen API, so the player's
  /// full-screen button does nothing. Answers whether it is on; a web view
  /// that cannot have it (macOS before 12.3) still plays, in the card only.
  static Future<bool> _enableElementFullScreen(int id) async {
    try {
      final enabled = await _fullScreenChannel.invokeMethod<bool>('enable', id);
      if (enabled == true) return true;
      Logs().w('The web view player cannot go full screen here');
    } catch (e, s) {
      Logs().w('Could not turn on full screen for the web view player', e, s);
    }
    return false;
  }

  static String _page(InlineEmbed embed) {
    final src = const HtmlEscape().convert(embed.embedUrl.toString());
    return '<!DOCTYPE html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}'
        'iframe{border:0;width:100%;height:100%}</style></head><body>'
        '<iframe src="$src" allow="autoplay; encrypted-media; fullscreen; '
        'picture-in-picture" allowfullscreen></iframe></body></html>';
  }

  void _showFullScreen(Widget view, void Function() onHidden) {
    _fullScreen = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    Navigator.of(context, rootNavigator: true)
        .push(
          PageRouteBuilder<void>(
            opaque: true,
            pageBuilder: (_, _, _) => ColoredBox(
              color: Colors.black,
              child: Center(child: view),
            ),
          ),
        )
        .then((_) {
          // Back pressed while full screen: the player is told to leave it.
          if (_fullScreen) onHidden();
          _fullScreen = false;
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        });
  }

  void _hideFullScreen() {
    if (!_fullScreen) return;
    _fullScreen = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  void dispose() {
    widget.handle.detach();
    // A chat that closes stops the sound with it.
    final controller = _controller;
    if (controller != null && !_failed) {
      try {
        controller.loadHtmlString('').catchError((_) {});
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_failed || controller == null) {
      return _OpenInBrowser(link: widget.embed.link ?? widget.embed.embedUrl);
    }
    return ColoredBox(
      color: Colors.black,
      child: WebViewWidget(controller: controller),
    );
  }
}

/// What a player that could not start shows in its place, at the size the
/// player had: the link, to open in the browser.
class _OpenInBrowser extends StatelessWidget {
  final Uri link;

  const _OpenInBrowser({required this.link});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox.expand(
      key: const ValueKey('embed-fallback'),
      child: ColoredBox(
        color: theme.colorScheme.surfaceContainerHigh,
        child: Center(
          child: TextButton.icon(
            onPressed: () => UrlLauncher(context, link.toString()).launchUrl(),
            icon: const Icon(Icons.open_in_browser),
            label: Text(L10n.of(context).openLinkInBrowser),
          ),
        ),
      ),
    );
  }
}

/// A page's video file played by the app's own video player (video_player,
/// as chat videos are): it starts on its own, a tap pauses and resumes it,
/// and the bar under it seeks.
class _FileVideo extends StatefulWidget {
  final InlineEmbed embed;
  final InlineEmbedHandle handle;

  const _FileVideo({required this.embed, required this.handle});

  @override
  State<_FileVideo> createState() => _FileVideoState();
}

class _FileVideoState extends State<_FileVideo> {
  late final VideoPlayerController _controller =
      VideoPlayerController.networkUrl(
        widget.embed.embedUrl,
        viewType: eventVideoViewType,
      );
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.handle.attach(_controller.pause);
    _controller.initialize().then(
      (_) {
        if (!mounted) return;
        setState(() {});
        _controller.play();
      },
      onError: (Object e, StackTrace s) {
        Logs().w('Could not play ${widget.embed.embedUrl}', e, s);
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  @override
  void dispose() {
    widget.handle.detach();
    _controller.dispose();
    super.dispose();
  }

  void _toggle() =>
      _controller.value.isPlaying ? _controller.pause() : _controller.play();

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (_failed) {
      child = const Center(
        child: Icon(Icons.error_outline, color: Colors.white70),
      );
    } else if (!_controller.value.isInitialized) {
      child = const Center(child: CircularProgressIndicator.adaptive());
    } else {
      child = GestureDetector(
        onTap: _toggle,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: _controller,
              builder: (context, value, _) => value.isPlaying
                  ? const SizedBox.shrink()
                  : const Center(
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 48,
                      ),
                    ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: VideoProgressIndicator(
                _controller,
                allowScrubbing: true,
                padding: const EdgeInsets.only(top: 12),
              ),
            ),
          ],
        ),
      );
    }
    return ColoredBox(color: Colors.black, child: child);
  }
}
