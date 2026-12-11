// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:matrix/matrix.dart';

/// The original HTML of an email bridged from Fastmail.
///
/// The email bridge sends each email as its original HTML, a text/html
/// `m.file` event marked [originalKey], followed by the email's text and
/// its attachments. Since bridge 30e0f10 every one of those events carries
/// the email's JMAP id under [idKey]. In a room the bridge made
/// ([fromEmailBridge]) Seam hides the original's file bubble and puts a
/// "View original email" link under the text (see [EmailOriginals]).
abstract final class EmailOriginal {
  static const originalKey = 'net.graysons.email.original';
  static const idKey = 'net.graysons.email.id';

  /// The email's exact subject, on the text of the first email of a
  /// thread.
  static const subjectKey = 'net.graysons.email.subject';

  /// The bridge's room state saying which of its contracts a room supports,
  /// sent by its bot in every room it makes.
  static const capabilitiesType = 'net.graysons.email.capabilities';

  /// Whether [room] was made by the email bridge: its `m.bridge` state names
  /// a bot, and that bot published [capabilitiesType].
  static bool fromEmailBridge(Room room) {
    final bot = RoomBridge.fromState(room)?.bot;
    if (bot == null) return false;
    return room.getState(capabilitiesType)?.senderId == bot;
  }

  /// Whether [event] carries [originalKey], wherever it was sent.
  static bool isMarked(Event event) =>
      event.type == EventTypes.Message && event.content[originalKey] == true;

  /// Whether [event] is an email's original in a room of the email bridge,
  /// which the timeline leaves out.
  static bool hides(Event event) =>
      isMarked(event) && fromEmailBridge(event.room);

  /// The email's JMAP id on [event], if it has one.
  static String? idOf(Event event) {
    final id = event.content[idKey];
    return id is String && id.isNotEmpty ? id : null;
  }
}

/// Which email text in a timeline has which original (see [EmailOriginal]).
///
/// A text pairs with the original that has its [EmailOriginal.idKey]. An
/// event without the key, bridged before it was added, pairs with the
/// message just before it when that is an original from the same sender
/// without the key, as the bridge sends an email's original right before
/// its text.
class EmailOriginals {
  final Map<String, Event> _byText;

  const EmailOriginals._(this._byText);

  static const none = EmailOriginals._({});

  /// The pairs among [events], newest first as a timeline holds them.
  factory EmailOriginals.of(List<Event> events) {
    final byId = <String, Event>{};
    final rooms = <String, bool>{};
    bool bridged(Room room) =>
        rooms[room.id] ??= EmailOriginal.fromEmailBridge(room);
    for (final event in events) {
      if (!EmailOriginal.isMarked(event)) continue;
      final id = EmailOriginal.idOf(event);
      if (id != null) byId.putIfAbsent(id, () => event);
    }
    // Most rooms have no originals at all.
    if (byId.isEmpty && !events.any(EmailOriginal.isMarked)) {
      return none;
    }
    final byText = <String, Event>{};
    for (var i = 0; i < events.length; i++) {
      final event = events[i];
      if (event.type != EventTypes.Message ||
          EmailOriginal.isMarked(event) ||
          !const {
            MessageTypes.Text,
            MessageTypes.Notice,
            MessageTypes.Emote,
          }.contains(event.messageType) ||
          !bridged(event.room)) {
        continue;
      }
      final id = EmailOriginal.idOf(event);
      Event? original;
      if (id != null) {
        original = byId[id];
      } else {
        // The message just before, skipping reactions, edits and the
        // bridge's status events, which are not messages.
        final before = events
            .skip(i + 1)
            .where(
              (e) =>
                  e.type == EventTypes.Message &&
                  e.relationshipType != RelationshipTypes.edit,
            )
            .firstOrNull;
        if (before != null &&
            EmailOriginal.isMarked(before) &&
            EmailOriginal.idOf(before) == null &&
            before.senderId == event.senderId) {
          original = before;
        }
      }
      if (original != null && original.room.id == event.room.id) {
        byText[event.eventId] = original;
      }
    }
    return byText.isEmpty ? none : EmailOriginals._(byText);
  }

  /// The original of the email whose text [event] is, or null.
  Event? of(Event? event) => event == null ? null : _byText[event.eventId];
}
