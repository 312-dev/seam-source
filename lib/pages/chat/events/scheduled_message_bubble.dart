// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/message_content.dart';
import 'package:fluffychat/pages/chat/schedule_message_picker.dart';
import 'package:fluffychat/utils/scheduled_messages.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A message the homeserver holds to send later, at the foot of the chat
/// as iMessage shows one: the user's own bubble, outlined with a dashed
/// line in the colour of the user's sent bubbles and left unfilled, and under it a clock
/// and the time it goes out. A long press, a right click, or Shift+F10 or
/// the Menu key while it has focus call [onMenu] with the bubble to lift.
class ScheduledMessageBubble extends StatelessWidget {
  final ScheduledMessage message;

  /// The time the label counts from ("Today", "Tomorrow").
  final DateTime now;

  /// The colour of the network the message goes out on (see
  /// `NetworkColors.bubbleColorOf`), or null for the theme's: the colour of
  /// the user's sent bubbles there, which the outline takes.
  final Color? networkColor;

  final void Function(LiftableBubbleState bubble, {bool byKeyboard})? onMenu;

  const ScheduledMessageBubble({
    required this.message,
    required this.now,
    this.networkColor,
    this.onMenu,
    super.key,
  });

  /// The dashed outline's stroke, its dashes and the gaps between them.
  static const double strokeWidth = 1.5;
  static const double dash = 6;
  static const double gap = 4;

  /// As wide as a text message's bubble may be.
  static const double maxWidth = 325;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final (outline, _) = theme.ownBubbleColors(networkColor);
    final text = message.text;
    final time = formatScheduledTime(context, message.sendAt, now);
    final onMenu = this.onMenu;

    return Semantics(
      container: true,
      label: l10n.scheduledMessageLabel(time),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Message.rowInset,
          vertical: 2,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            LiftableBubble(
              alignRight: true,
              builder: (context, bubble) {
                void open({bool byKeyboard = false}) =>
                    onMenu?.call(bubble, byKeyboard: byKeyboard);
                return Focus(
                  canRequestFocus: onMenu != null,
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    final shiftF10 =
                        event.logicalKey == LogicalKeyboardKey.f10 &&
                        HardwareKeyboard.instance.isShiftPressed;
                    if (shiftF10 ||
                        event.logicalKey == LogicalKeyboardKey.contextMenu) {
                      open(byKeyboard: true);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: GestureDetector(
                    key: ValueKey('scheduled-${message.delayId}'),
                    behavior: HitTestBehavior.opaque,
                    onLongPress: onMenu == null ? null : open,
                    onSecondaryTap: onMenu == null ? null : open,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: maxWidth),
                      child: CustomPaint(
                        painter: DashedBubblePainter(
                          color: outline,
                          borderRadius: BorderRadius.circular(
                            Message.bubbleRadius,
                          ),
                        ),
                        child: Padding(
                          padding: MessageContent.textPadding,
                          child: Text(
                            text ?? l10n.scheduledOnAnotherDevice,
                            style: TextStyle(
                              fontSize: AppConfig.messageFontSize,
                              color: text == null
                                  ? theme.colorScheme.onSurfaceVariant
                                  : theme.colorScheme.onSurface,
                              fontStyle: text == null ? FontStyle.italic : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Icon(
                    Icons.schedule_outlined,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  Text(
                    time,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Draws [borderRadius]'s rounded rectangle around the child as a dashed
/// line of [color], inside the bounds so that the whole stroke shows.
class DashedBubblePainter extends CustomPainter {
  final Color color;
  final BorderRadius borderRadius;
  final double strokeWidth;
  final double dash;
  final double gap;

  const DashedBubblePainter({
    required this.color,
    required this.borderRadius,
    this.strokeWidth = ScheduledMessageBubble.strokeWidth,
    this.dash = ScheduledMessageBubble.dash,
    this.gap = ScheduledMessageBubble.gap,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final outline = Path()..addRRect(borderRadius.toRRect(rect));
    final dashes = Path();
    for (final metric in outline.computeMetrics()) {
      // Dashes spread evenly round the whole outline, so the last gap
      // matches the rest where the line closes.
      final count = (metric.length / (dash + gap)).floor().clamp(1, 1 << 20);
      final step = metric.length / count;
      final length = step * dash / (dash + gap);
      for (var i = 0; i < count; i++) {
        dashes.addPath(
          metric.extractPath(i * step, i * step + length),
          Offset.zero,
        );
      }
    }
    canvas.drawPath(
      dashes,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(DashedBubblePainter oldDelegate) =>
      color != oldDelegate.color ||
      borderRadius != oldDelegate.borderRadius ||
      strokeWidth != oldDelegate.strokeWidth ||
      dash != oldDelegate.dash ||
      gap != oldDelegate.gap;
}
