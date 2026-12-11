// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:matrix/matrix.dart';

/// The events the app has shown a local notification for, so each event
/// notifies once.
///
/// The SDK emits `Client.onNotification` while it handles a sync, before the
/// sync is stored. When handling or storing it fails, the sync loop asks
/// again from the same position after `Client.syncErrorTimeoutSec` (3
/// seconds) and emits the same events again, for as long as the failure
/// lasts. Shown each time, an event alerts again under the same id every 3
/// seconds.
///
/// An invite's notification has the id `invite_for_<room>`, so a second
/// invite to the same room within [capacity] notifications stays silent.
class NotifiedEvents {
  NotifiedEvents({this.capacity = 1000});

  /// How many events are remembered; the oldest are let go first.
  final int capacity;

  // Set literals keep insertion order, so the first is the oldest.
  final _seen = <String>{};

  /// Whether [event] has not notified before, remembering it if so.
  bool firstTime(Event event) {
    final key = '${event.room.id}|${event.eventId}';
    if (!_seen.add(key)) {
      Logs().w(
        'Notification: ${event.eventId} came again, as a sync was asked '
        'again; not shown twice',
      );
      return false;
    }
    while (_seen.length > capacity) {
      _seen.remove(_seen.first);
    }
    return true;
  }

  /// [events] without those that notified before.
  Stream<Event> onceEach(Stream<Event> events) => events.where(firstTime);
}
