// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// The [SelectionArea] the messages of a chat sit in, with what the
/// messages need to know about it.
///
/// Only the text of the message bubbles can be selected: selection is off
/// for everything in [child] except what a [BubbleText] wraps. Dates,
/// times, sender names, reply quotes, reactions, the "edited" mark,
/// membership changes and the rest of the chat's chrome take no part in a
/// selection, and a drag across them selects the bubbles on either side.
///
/// A message bubble takes taps (to show its time, or open the options of a
/// failed send), and a tap a bubble takes never reaches the selection area,
/// which clears its selection on a tap. So while text is selected a bubble
/// asks [clearSelection] first and only acts on a tap that did not clear
/// one. Back clears a selection before it leaves the chat.
///
/// A right click opens the message's own menu and selects nothing: it
/// keeps a selection it lands on, so that Copy still has it, and clears
/// one it lands beside.
class ChatSelectionArea extends StatefulWidget {
  const ChatSelectionArea({
    super.key,
    required this.child,
    this.onSelectionChanged,
  });

  final Widget child;

  /// Called as [SelectionArea.onSelectionChanged] is.
  final ValueChanged<SelectedContent?>? onSelectionChanged;

  /// The nearest chat selection area, if any.
  static ChatSelectionAreaState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ChatSelectionScope>()?.state;

  @override
  State<ChatSelectionArea> createState() => ChatSelectionAreaState();
}

class ChatSelectionAreaState extends State<ChatSelectionArea> {
  final _area = GlobalKey<SelectionAreaState>();
  final _bubbles = _BubbleTextDelegate();
  bool _hasSelection = false;

  @override
  void dispose() {
    _bubbles.dispose();
    super.dispose();
  }

  /// Whether any text is selected.
  bool get hasSelection => _hasSelection;

  /// Clears the selection and hides its toolbar and handles. Returns
  /// whether there was a selection to clear.
  bool clearSelection() {
    if (!_hasSelection) return false;
    final region = _area.currentState?.selectableRegion;
    region?.clearSelection();
    region?.hideToolbar();
    setState(() => _hasSelection = false);
    return true;
  }

  void _onSelectionChanged(SelectedContent? content) {
    final has = content != null && content.plainText.isNotEmpty;
    if (has != _hasSelection) setState(() => _hasSelection = has);
    widget.onSelectionChanged?.call(content);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_hasSelection,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) clearSelection();
    },
    child: _ChatSelectionScope(
      state: this,
      hasSelection: _hasSelection,
      child: Listener(
        onPointerDown: (event) => _bubbles.secondaryPress =
            event.buttons & kSecondaryMouseButton != 0,
        child: SelectionArea(
          key: _area,
          onSelectionChanged: _onSelectionChanged,
          child: SelectionContainer(
            delegate: _bubbles,
            child: Builder(
              builder: (context) => _BubbleTextScope(
                registrar: SelectionContainer.maybeOf(context),
                child: SelectionContainer.disabled(child: widget.child),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ChatSelectionScope extends InheritedWidget {
  const _ChatSelectionScope({
    required this.state,
    required this.hasSelection,
    required super.child,
  });

  final ChatSelectionAreaState state;
  final bool hasSelection;

  @override
  bool updateShouldNotify(_ChatSelectionScope oldWidget) =>
      hasSelection != oldWidget.hasSelection;
}

/// Holds the text of the bubbles ([BubbleText]) for the selection area.
///
/// A double-click, triple-click or long press selects a word or paragraph
/// only where it lands on bubble text. [SelectableRegion] would otherwise
/// select the word nearest to it, so that a double-click on a date or a
/// sender's name would select a word in the bubble beside it.
///
/// A right click selects no word at all. On macOS and iOS
/// [SelectableRegion] selects the word under a right click, as their text
/// fields do, but in a chat a right click opens the message's menu. So a
/// select-word that comes from a right click leaves a selection it lands
/// on as it is and clears any other, as [SelectableRegion] does on
/// Windows and Linux.
class _BubbleTextDelegate extends StaticSelectionContainerDelegate {
  /// Whether the last press on the chat was a right click. A select-word
  /// comes from the press before it, the right click's after the press
  /// timeout or once the press ends, so this holds until the next press.
  bool secondaryPress = false;

  @override
  SelectionResult handleSelectWord(SelectWordSelectionEvent event) {
    if (secondaryPress) {
      return _onSelection(event.globalPosition)
          ? SelectionResult.end
          : _selectNothing();
    }
    return _onText(event.globalPosition)
        ? super.handleSelectWord(event)
        : _selectNothing();
  }

  @override
  SelectionResult handleSelectParagraph(SelectParagraphSelectionEvent event) =>
      _onText(event.globalPosition)
      ? super.handleSelectParagraph(event)
      : _selectNothing();

  bool _onText(Offset globalPosition) => selectables.any((selectable) {
    final transform = selectable.getTransformTo(null);
    return selectable.boundingBoxes.any(
      (box) =>
          MatrixUtils.transformRect(transform, box).contains(globalPosition),
    );
  });

  bool _onSelection(Offset globalPosition) => selectables.any((selectable) {
    final transform = selectable.getTransformTo(null);
    return selectable.value.selectionRects.any(
      (rect) =>
          MatrixUtils.transformRect(transform, rect).contains(globalPosition),
    );
  });

  SelectionResult _selectNothing() {
    handleClearSelection(const ClearSelectionEvent());
    return SelectionResult.end;
  }
}

/// The registrar of the bubbles' text ([_BubbleTextDelegate]), which
/// [BubbleText] hands back to the bubble text under the
/// [SelectionContainer.disabled] that turns selection off for the rest of
/// the chat.
class _BubbleTextScope extends InheritedWidget {
  const _BubbleTextScope({required this.registrar, required super.child});

  final SelectionRegistrar? registrar;

  @override
  bool updateShouldNotify(_BubbleTextScope oldWidget) =>
      registrar != oldWidget.registrar;
}

/// Text of a message bubble, which a [ChatSelectionArea] lets the user
/// select (see there). Elsewhere [child] is selectable as any text is.
class BubbleText extends StatelessWidget {
  const BubbleText({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final registrar = context
        .dependOnInheritedWidgetOfExactType<_BubbleTextScope>()
        ?.registrar;
    if (registrar == null) return child;
    return SelectionRegistrarScope(registrar: registrar, child: child);
  }
}
