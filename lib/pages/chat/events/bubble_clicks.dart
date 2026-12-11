// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';

import 'package:fluffychat/pages/chat/chat_selection_area.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Whether a click now selects a message rather than doing what a click
/// does: Cmd held on a Mac, Ctrl on Windows and Linux, as a click selects
/// in a list of files there. A phone has no such click; its way in is the
/// message menu's Select.
bool isSelectClick() =>
    PlatformInfos.isDesktop &&
    (PlatformInfos.isMacOS
        ? HardwareKeyboard.instance.isMetaPressed
        : HardwareKeyboard.instance.isControlPressed);

/// What a tap or click on a message bubble does on a desktop, where the
/// text in the bubble is selected with the mouse.
///
/// A gesture recognizer on the bubble would win every click from the
/// chat's selection area, which then never sees a double-click (select a
/// word) or a drag (select a range). So a mouse click is watched with a
/// [Listener], which takes part in no gesture arena, and runs [onTap] only
/// when it was a single click: not moved, not followed within the
/// double-tap timeout by another press, not one that ended a selection
/// (the selection area clears it), and leaving no text selected when the
/// timeout ends. A click that ends a selection starts no timeout, so the
/// second press of a double-click made while text was selected arrives as
/// a first click; the word that double-click selects is what keeps the
/// time hidden. A click with the select key held
/// ([isSelectClick]) runs [onSelectClick] instead, at once. Touch on a
/// desktop's screen taps as on a phone.
///
/// With [onTap] and [onSelectClick] null a click does nothing, but the
/// widget stays in the tree, so a bubble whose tap comes and goes
/// (selection mode, a failed send) keeps its subtree and the state in it,
/// such as a playing link card.
class BubbleClicks extends StatefulWidget {
  const BubbleClicks({
    super.key,
    required this.onTap,
    this.onSelectClick,
    required this.child,
  });

  final VoidCallback? onTap;
  final VoidCallback? onSelectClick;
  final Widget child;

  @override
  State<BubbleClicks> createState() => _BubbleClicksState();
}

class _BubbleClicksState extends State<BubbleClicks> {
  Offset? _down;
  bool _endsSelection = false;
  bool _selects = false;
  Timer? _pending;

  @override
  void dispose() {
    _pending?.cancel();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if ((widget.onTap == null && widget.onSelectClick == null) ||
        event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton) {
      return;
    }
    if (_pending?.isActive ?? false) {
      // The second press of a double-click.
      _pending!.cancel();
      _down = null;
      return;
    }
    _down = event.position;
    _selects = widget.onSelectClick != null && isSelectClick();
    _endsSelection = ChatSelectionArea.maybeOf(context)?.hasSelection ?? false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    final down = _down;
    if (down != null &&
        (event.position - down).distance > computeHitSlop(event.kind, null)) {
      _down = null;
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (_down == null) return;
    _down = null;
    if (_selects) {
      widget.onSelectClick!();
      return;
    }
    if (_endsSelection) return;
    _pending = Timer(kDoubleTapTimeout, () {
      if (!mounted) return;
      if (ChatSelectionArea.maybeOf(context)?.hasSelection ?? false) return;
      widget.onTap?.call();
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerUp,
    onPointerCancel: (_) => _down = null,
    child: GestureDetector(
      supportedDevices: const {
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.unknown,
      },
      onTap: widget.onTap == null
          ? null
          : () {
              if (ChatSelectionArea.maybeOf(context)?.clearSelection() ??
                  false) {
                return;
              }
              widget.onTap?.call();
            },
      child: widget.child,
    ),
  );
}
