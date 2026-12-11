// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/sender_user_builder.dart';
import 'package:fluffychat/utils/imessage_threads.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// What the messages of an iMessage chat need to show its threads (see
/// [IMessageThreads]): the threads of its timeline, and how to open one
/// over the chat. Inside the open thread [inOverlay] is set: its messages
/// neither quote nor link to the thread they are in.
class IMessageThreadScope extends InheritedWidget {
  final Timeline? timeline;

  /// Opens the thread [root] starts over the chat; null inside it.
  final void Function(Event root)? onOpen;

  final bool inOverlay;

  const IMessageThreadScope({
    required this.timeline,
    required this.onOpen,
    this.inOverlay = false,
    required super.child,
    super.key,
  });

  static IMessageThreadScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<IMessageThreadScope>();

  /// The threads of [timeline], or null outside an iMessage chat.
  IMessageThreads? threadsFor(Event event) {
    final timeline = this.timeline;
    if (timeline == null || !isIMessageRoom(event.room)) return null;
    return IMessageThreads.of(timeline);
  }

  @override
  bool updateShouldNotify(IMessageThreadScope oldWidget) =>
      timeline != oldWidget.timeline ||
      inOverlay != oldWidget.inOverlay ||
      (onOpen == null) != (oldWidget.onOpen == null);
}

/// The link under the first message of an iMessage thread that opens the
/// thread: an M3 text button reading how many replies it has.
class ThreadRepliesLink extends StatelessWidget {
  final int count;
  final VoidCallback onPressed;

  const ThreadRepliesLink({
    required this.count,
    required this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context) => TextButton.icon(
    style: TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    onPressed: onPressed,
    icon: const Icon(Icons.forum_outlined, size: 18),
    label: Text(L10n.of(context).countReplies(count)),
  );
}

/// The line a later reply in an iMessage thread shows in place of the quote
/// of the thread's first message, which the first reply already quotes: a
/// thread icon and "In thread · sender of the first message", in the
/// quote's colours.
class ThreadReplyLine extends StatelessWidget {
  final Event rootEvent;
  final bool ownMessage;
  final Color? foregroundColor;

  const ThreadReplyLine(
    this.rootEvent, {
    this.ownMessage = false,
    this.foregroundColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The colour of a quote's sender (see ReplyContent).
    final color =
        foregroundColor ?? theme.bubbleAccentColor(ownMessage: ownMessage);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.forum_outlined, size: 16, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: SenderUserBuilder(
            event: rootEvent,
            builder: (context, user) => Text(
              L10n.of(context).inThreadOf(
                user?.calcDisplayname() ??
                    rootEvent.senderFromMemoryOrFallback.calcDisplayname(),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(color: color),
            ),
          ),
        ),
      ],
    );
  }
}
