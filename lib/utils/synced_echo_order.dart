// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:matrix/matrix.dart';

/// Puts the user's own message where the server ordered it in an open room
/// timeline once the server's copy of it arrives in the sync.
///
/// The SDK shows a message being sent at the newest end and then updates it
/// in that place, when it is sent and when it comes down the sync. Events
/// the server took before it that reach this device after it was shown (a
/// bridge backfilling a new chat, say) are put in newer than it, so the
/// message stays above them though the server has it after them. The SDK's
/// store moves a message to the newest end of its synced events when it
/// comes down the sync (`MatrixSdkDatabase.storeEventUpdate`); this does
/// the same in the open timeline, below any messages still being sent, so
/// the chat looks the same when it is opened again.
///
/// Wire [onInsert] and [onChange] to the timeline's callbacks of the same
/// names and [attach] it once the timeline is open.
class SyncedEchoOrder {
  /// Transaction IDs of the user's messages shown before the server's copy
  /// of them arrived.
  final _unsynced = <String>{};

  /// Notes the messages [timeline] opened with that are still being sent.
  void attach(Timeline timeline) => timeline.events.forEach(_note);

  void onInsert(Timeline timeline, int index) {
    if (index < timeline.events.length) _note(timeline.events[index]);
  }

  void onChange(Timeline timeline, int index) {
    final events = timeline.events;
    if (index >= events.length) return;
    final event = events[index];
    if (!event.status.isSynced) {
      _note(event);
      return;
    }
    final txid = event.transactionId;
    if (txid == null || !_unsynced.remove(txid)) return;
    final newest = events.indexWhere((e) => e.status.isSynced);
    if (newest < 0 || newest >= index) return;
    events.insert(newest, events.removeAt(index));
  }

  void _note(Event event) {
    if (event.status.isSynced) return;
    _unsynced.add(event.transactionId ?? event.eventId);
  }
}
