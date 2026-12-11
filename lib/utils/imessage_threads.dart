// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:matrix/matrix.dart';

/// Whether [room] is a chat on the iMessage bridge. A direct chat tells by
/// its ghost's user id; a group by the network its bridge state names.
bool isIMessageRoom(Room room) {
  if (NetworkColors.bridgeIdOf(room) == 'imessage') return true;
  final network = MatrixFeatures.forClient(room.client).bridgeOf(room)?.network;
  return network?.toLowerCase() == 'imessage';
}

/// The threads of an iMessage chat's loaded timeline.
///
/// iMessage records only a thread's first message as what each reply in it
/// answers, and the bridge hands every one over as an `m.in_reply_to` to
/// that message. A thread here is that first message, its root, with every
/// message replying to it, and with any message in a genuine `m.thread` on
/// it. A reply to a reply belongs to the thread of the message it answers.
class IMessageThreads {
  /// The replies of each root, oldest first, by the root's event ID.
  final Map<String, List<Event>> _replies;

  /// The root of each reply, by the reply's event ID.
  final Map<String, String> _rootOf;

  /// The events looked at, by event ID.
  final Map<String, Event> _byId;

  IMessageThreads._(this._replies, this._rootOf, this._byId);

  static final _cache = Expando<({Object signature, IMessageThreads threads})>(
    'iMessage threads',
  );

  /// The threads of [timeline], worked out again only once its events have
  /// changed.
  static IMessageThreads of(Timeline timeline) {
    final events = timeline.events;
    final signature = (
      events.length,
      events.firstOrNull?.eventId,
      events.lastOrNull?.eventId,
      events.where((event) => event.redacted).length,
    );
    final cached = _cache[timeline];
    if (cached != null && cached.signature == signature) {
      return cached.threads;
    }
    final threads = IMessageThreads.from(events);
    _cache[timeline] = (signature: signature, threads: threads);
    return threads;
  }

  /// The threads among [events], in any order.
  factory IMessageThreads.from(Iterable<Event> events) {
    final byId = {for (final event in events) event.eventId: event};
    String? targetOf(Event event) {
      if (event.redacted) return null;
      if (event.type != EventTypes.Message &&
          event.type != EventTypes.Sticker &&
          event.type != EventTypes.Encrypted) {
        return null;
      }
      if (event.relationshipType == RelationshipTypes.edit) return null;
      if (event.relationshipType == RelationshipTypes.thread) {
        return event.relationshipEventId;
      }
      return event.inReplyToEventId();
    }

    final replies = <String, List<Event>>{};
    final rootOf = <String, String>{};
    for (final event in events) {
      var root = targetOf(event);
      if (root == null) continue;
      // Up to the first message: a reply to a reply is in its thread.
      final seen = {event.eventId};
      while (true) {
        final parent = byId[root];
        final up = parent == null ? null : targetOf(parent);
        if (up == null || !seen.add(root!)) break;
        root = up;
      }
      if (root == event.eventId) continue;
      rootOf[event.eventId] = root!;
      (replies[root] ??= []).add(event);
    }
    for (final list in replies.values) {
      list.sort((a, b) => a.originServerTs.compareTo(b.originServerTs));
    }
    return IMessageThreads._(replies, rootOf, byId);
  }

  /// The replies to [rootId], oldest first; empty for a message that starts
  /// no thread.
  List<Event> repliesTo(String rootId) => _replies[rootId] ?? const [];

  /// The loaded event [eventId], or null.
  Event? eventOf(String eventId) => _byId[eventId];

  /// The root of the thread [eventId] replies in, or null for a message
  /// that is no reply.
  String? rootOf(String eventId) => _rootOf[eventId];

  /// Whether [eventId] replies in a thread that had a reply before it.
  bool isLaterReply(String eventId) {
    final root = _rootOf[eventId];
    if (root == null) return false;
    final replies = _replies[root]!;
    return replies.isNotEmpty && replies.first.eventId != eventId;
  }
}
