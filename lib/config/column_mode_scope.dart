// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:ui' show FlutterView;

import 'package:fluffychat/config/themes.dart';
import 'package:material_ui/material_ui.dart';

/// Whether a window shows two columns, for the widgets below it that need
/// only that answer ([FluffyThemes.isColumnMode]).
///
/// Reading the window's width makes a widget rebuild on every width
/// change: during a live resize, every step, though the answer stays the
/// same until the width crosses [FluffyThemes.columnModeWidth]. Below this
/// scope a widget rebuilds only when the answer changes.
///
/// `AppZoomScope` puts one in every window, under its zoomed
/// [MediaQuery]. Nothing below it may give the window a different size:
/// a widget that reads the answer here is not told of a size change it
/// does not see. A part laid out at a size of its own (a [MediaQuery] of
/// another size between it and this scope) and a part of another window
/// get no answer here, and [FluffyThemes.isColumnMode] reads their own
/// size.
class ColumnModeScope extends StatelessWidget {
  final Widget child;

  const ColumnModeScope({required this.child, super.key});

  /// Whether the window around [context] shows two columns, or null where
  /// this scope cannot answer for it: none above it, or the size or the
  /// window around [context] is not the one the scope saw.
  ///
  /// Makes [context] depend on the answer only, not on the width.
  static bool? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ColumnMode>();
    if (scope == null) return null;
    // Read without depending on it: the size only checks that [context]
    // is laid out at the size the scope answered for.
    final size = context.getInheritedWidgetOfExactType<MediaQuery>()?.data.size;
    if (size != scope.size || View.maybeOf(context) != scope.view) {
      return null;
    }
    return scope.columnMode;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return _ColumnMode(
      columnMode: FluffyThemes.isColumnModeByWidth(size.width),
      size: size,
      view: View.maybeOf(context),
      child: child,
    );
  }
}

class _ColumnMode extends InheritedWidget {
  final bool columnMode;

  /// The size [columnMode] was decided for.
  final Size size;

  final FlutterView? view;

  const _ColumnMode({
    required this.columnMode,
    required this.size,
    required this.view,
    required super.child,
  });

  // Not on a size change alone: that is the point of the scope.
  @override
  bool updateShouldNotify(_ColumnMode oldWidget) =>
      columnMode != oldWidget.columnMode || view != oldWidget.view;
}
