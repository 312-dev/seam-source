// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/column_mode_scope.dart';
import 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' show Logs;

export 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart'
    show AppZoomStep;

/// What the app-wide zoom adds around a window's content, put in the
/// `builder` of its app:
///
/// * the shortcuts, Ctrl (Cmd on macOS) with plus, minus and 0. Equal and
///   add both zoom in, as the plus key is one or the other by layout, and
///   each also with Shift, as a layout may need it for the character;
/// * [MediaQuery] data matching the zoomed layout, as the platform reports
///   the window at its own scale;
/// * a [ColumnModeScope] under it, so a widget that needs only whether the
///   window shows two columns does not rebuild on every width change;
/// * a brief chip with the new level after each change;
/// * a warning in the log when one of the keys reaches the app and changes
///   nothing, saying where it stopped.
///
/// A view that uses these keys itself, such as the photo viewer, holds
/// [AppZoomController.suppress] while it is open and keeps them. On macOS
/// the View menu's Zoom In, Zoom Out and Actual Size carry Cmd with equal,
/// minus and 0, so AppKit hands those to the menu
/// ([AppZoomController.step]) before the app sees them.
class AppZoomScope extends StatefulWidget {
  final Widget child;

  /// The controller to use; the app's own by default.
  final AppZoomController? controller;

  /// Whether Cmd rather than Ctrl is the shortcut modifier; true on macOS
  /// by default.
  final bool? useMeta;

  const AppZoomScope({
    super.key,
    required this.child,
    this.controller,
    this.useMeta,
  });

  /// How long the chip stays up after a change.
  static const chipDuration = Duration(milliseconds: 1200);

  @override
  State<AppZoomScope> createState() => _AppZoomScopeState();
}

class _AppZoomScopeState extends State<AppZoomScope> {
  Timer? _hideChip;
  bool _chipVisible = false;
  int _seenChanges = 0;

  AppZoomController get _controller =>
      widget.controller ?? AppZoomController.instance;

  @override
  void initState() {
    super.initState();
    _seenChanges = _controller.changes;
    _controller.addListener(_onChanged);
    HardwareKeyboard.instance.addHandler(_noteZoomKey);
  }

  @override
  void didUpdateWidget(AppZoomScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.controller ?? AppZoomController.instance;
    if (old != _controller) {
      old.removeListener(_onChanged);
      _seenChanges = _controller.changes;
      _controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _hideChip?.cancel();
    _controller.removeListener(_onChanged);
    HardwareKeyboard.instance.removeHandler(_noteZoomKey);
    super.dispose();
  }

  bool get _useMeta =>
      widget.useMeta ?? defaultTargetPlatform == TargetPlatform.macOS;

  /// Logs a zoom key that reached the app and changed nothing, with the step
  /// it stopped at, so the log shows why. A view that keeps the keys for
  /// itself ([AppZoomController.suppress]) is not logged: the key is its.
  /// Never handles the key.
  bool _noteZoomKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (!_bindings.keys.whereType<SingleActivator>().any(
      (activator) => activator.trigger == key,
    )) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (!(_useMeta ? keyboard.isMetaPressed : keyboard.isControlPressed)) {
      return false;
    }
    final controller = _controller;
    if (controller.suppressed) return false;
    final before = controller.changes;
    final focus = FocusManager.instance.primaryFocus;
    final focusInside =
        focus?.context?.findAncestorStateOfType<_AppZoomScopeState>() == this;
    // After the key has gone through the app's shortcuts.
    scheduleMicrotask(() {
      if (!mounted || controller.changes != before) return;
      final reason = !controller.enabled
          ? 'the zoom is off on this platform'
          : !focusInside
          ? 'the focus ($focus) is outside the app zoom, so its shortcuts '
                'never saw the key'
          : 'the zoom shortcut did not run';
      Logs().w('App zoom: ${key.keyLabel} reached the app, but $reason');
    });
    return false;
  }

  void _onChanged() {
    final changed = _controller.changes != _seenChanges;
    _seenChanges = _controller.changes;
    if (changed) {
      _hideChip?.cancel();
      _hideChip = Timer(AppZoomScope.chipDuration, () {
        if (mounted) setState(() => _chipVisible = false);
      });
      _chipVisible = true;
    }
    setState(() {});
  }

  Map<ShortcutActivator, Intent> get _bindings {
    final meta = _useMeta;
    Map<ShortcutActivator, Intent> keys(
      Iterable<LogicalKeyboardKey> logical,
      AppZoomStep intent,
    ) => {
      for (final key in logical)
        for (final shift in const [false, true])
          SingleActivator(key, control: !meta, meta: meta, shift: shift):
              AppZoomIntent(intent),
    };
    return {
      ...keys(const [
        LogicalKeyboardKey.equal,
        LogicalKeyboardKey.add,
        LogicalKeyboardKey.numpadAdd,
      ], AppZoomStep.zoomIn),
      ...keys(const [
        LogicalKeyboardKey.minus,
        LogicalKeyboardKey.numpadSubtract,
      ], AppZoomStep.zoomOut),
      ...keys(const [
        LogicalKeyboardKey.digit0,
        LogicalKeyboardKey.numpad0,
      ], AppZoomStep.reset),
    };
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final zoom = controller.level;
    // Always a MediaQuery, whatever the zoom: the app below keeps its place
    // in the tree, and so its state, when the zoom changes. Without one at
    // 100% the app would move one level down on the first change, and a part
    // of it that holds a GlobalKey (the pages) would keep its state while the
    // parts around it started over, such as the title bar losing the chat
    // list that registered with it.
    final data = MediaQuery.of(context);
    final content = MediaQuery(
      data: zoom == 1.0
          ? data
          : data.copyWith(
              size: data.size / zoom,
              devicePixelRatio: data.devicePixelRatio * zoom,
              padding: data.padding / zoom,
              viewPadding: data.viewPadding / zoom,
              viewInsets: data.viewInsets / zoom,
            ),
      child: ColumnModeScope(child: widget.child),
    );
    return Shortcuts(
      shortcuts: _bindings,
      child: Actions(
        actions: {AppZoomIntent: _AppZoomAction(controller)},
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            content,
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _chipVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: _ZoomChip(percent: controller.percent),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The intent behind each zoom key, carrying its [AppZoomStep].
class AppZoomIntent extends Intent {
  final AppZoomStep zoom;

  const AppZoomIntent(this.zoom);
}

class _ZoomChip extends StatelessWidget {
  final int percent;

  const _ZoomChip({required this.percent});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.inverseSurface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Text(
          '$percent%',
          key: const ValueKey('app-zoom-chip'),
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onInverseSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// Runs a zoom key on the controller.
///
/// Not enabled while a view handles the keys itself or on a platform that
/// does not zoom, so the key reaches whatever else listens for it.
class _AppZoomAction extends Action<AppZoomIntent> {
  final AppZoomController controller;

  _AppZoomAction(this.controller);

  @override
  bool isEnabled(AppZoomIntent intent) =>
      controller.enabled && !controller.suppressed;

  @override
  Object? invoke(AppZoomIntent intent) {
    controller.step(intent.zoom);
    return null;
  }
}
