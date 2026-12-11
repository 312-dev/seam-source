// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show AppBarTitleBand;
import 'package:matrix/matrix.dart';

/// The macOS window has no title bar strip of its own: Seam's content fills
/// it, and the close, minimize and zoom buttons float over the top left
/// corner (macos/Runner/WindowChromeChannel.swift). The window carries an
/// empty unified toolbar, so the band is a toolbar's height and the buttons
/// sit centred in it, where the chat list lays its own toolbar row.
///
/// [titleBarHeight] is how much of the window's top those buttons take, in
/// the window's own points, and [windowButtonsEnd] how far they reach from
/// its leading edge. Both are 0 in full screen, where the buttons slide
/// away, and follow the window as the runner reports each change.
abstract final class MacWindowChrome {
  static const _channel = MethodChannel('dev.threeonetwo.seam/window_chrome');

  /// The height of the band the window buttons float in, as last reported.
  static final titleBarHeight = ValueNotifier<double>(0);

  /// The distance from the window's leading edge to the end of the zoom
  /// button, as last reported: content beside the buttons starts after it.
  static final windowButtonsEnd = ValueNotifier<double>(0);

  /// Asks the window for [titleBarHeight] and [windowButtonsEnd] and keeps
  /// them up to date.
  static Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'changed':
          titleBarHeight.value = _points(call.arguments);
          await _readButtonsEnd();
        case 'isControlAt':
          final point = call.arguments as List<Object?>;
          return isControlAt(Offset(_points(point[0]), _points(point[1])));
      }
      return null;
    });
    try {
      titleBarHeight.value = _points(
        await _channel.invokeMethod<Object?>('titleBarHeight'),
      );
    } catch (e, s) {
      Logs().w('Unable to read the height of the title bar', e, s);
    }
    await _readButtonsEnd();
  }

  static Future<void> _readButtonsEnd() async {
    try {
      windowButtonsEnd.value = _points(
        await _channel.invokeMethod<Object?>('windowButtonsEnd'),
      );
    } catch (e, s) {
      Logs().w('Unable to read where the window buttons end', e, s);
    }
  }

  /// Whether a click at [position], in the window's points from its top
  /// left, lands on a control: something that answers a tap, as buttons and
  /// text fields do, by what it tells assistive technology. The window asks
  /// before it treats a double-click in the band as the title bar's.
  static bool isControlAt(Offset position) {
    final binding = WidgetsBinding.instance;
    final view = binding.platformDispatcher.implicitView;
    if (view == null) return false;
    final result = HitTestResult();
    binding.hitTestInView(result, position, view.viewId);
    return result.path.any(
      (entry) => switch (entry.target) {
        final RenderSemanticsGestureHandler target => target.onTap != null,
        final RenderSemanticsAnnotations target =>
          target.properties.button == true ||
              target.properties.textField == true ||
              target.properties.onTap != null,
        _ => false,
      },
    );
  }

  /// [points] of the window, such as [titleBarHeight] or [windowButtonsEnd],
  /// in the logical pixels of [context]. Below the app's zoom
  /// (`AppZoomScope`) a logical pixel is the zoom times a point, so content
  /// placed beside the window buttons there converts their reach first;
  /// above it the two are the same.
  static double toLogical(BuildContext context, double points) =>
      points *
      View.of(context).devicePixelRatio /
      MediaQuery.devicePixelRatioOf(context);

  static double _points(Object? value) => value is num ? value.toDouble() : 0;

  @visibleForTesting
  static void debugReset() {
    _channel.setMethodCallHandler(null);
    titleBarHeight.value = 0;
    windowButtonsEnd.value = 0;
  }
}

/// Keeps [child] clear of the macOS window buttons: the band they float in
/// ([MacWindowChrome.titleBarHeight]) is added to the top padding of the
/// [MediaQuery], as a phone's status bar is, and is the [AppBarTitleBand]
/// below it: a page's top app bar at the window's top lays its toolbar row
/// out in the band, after the window buttons, as a macOS toolbar does. The
/// chat list beside the chats draws its own toolbar row there (see
/// `ChatListHeader`).
///
/// Above the app's zoom, which rescales the padding with everything else, so
/// the band stays the height of the buttons at any zoom.
class MacTitleBarInset extends StatelessWidget {
  final Widget child;

  const MacTitleBarInset({required this.child, super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: MacWindowChrome.titleBarHeight,
    child: child,
    builder: (context, height, child) {
      final data = MediaQuery.of(context);
      final top = EdgeInsets.only(top: height);
      return MediaQuery(
        data: data.copyWith(
          padding: data.padding + top,
          viewPadding: data.viewPadding + top,
        ),
        child: ValueListenableBuilder<double>(
          valueListenable: MacWindowChrome.windowButtonsEnd,
          child: child,
          builder: (context, buttonsEnd, child) => AppBarTitleBand(
            height: height,
            start: buttonsEnd > 0 ? buttonsEnd + 8 : 0,
            child: child!,
          ),
        ),
      );
    },
  );
}
