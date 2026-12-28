// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:async';

import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

import 'media_backend.dart';
import 'media_classifier.dart';
import 'room_media_index.dart';

/// Keeps the [RoomMediaIndex] of the rooms whose media was browsed, so
/// opening the browser again can show the currently visible items without
/// a query or a request.
///
/// An index in use is never dropped. Of those nobody uses, the most
/// recently used are kept: at most [maxIdleRooms] of them, holding at most
/// [maxIdleItems] items between them. Every kept index is told about new
/// and deleted messages, so it is current when it is used again.
class MediaIndexCache {
  MediaIndexCache({
    this.maxIdleRooms = 12,
    this.maxIdleItems = 6000,
    RoomMediaIndex Function(Room room)? create,
  }) : _create = create ?? _indexOf;

  static final Expando<MediaIndexCache> _caches = Expando();

  /// The cache of [client]'s rooms, which starts listening to the client's
  /// events with the first index it hands out.
  static MediaIndexCache forClient(Client client) =>
      _caches[client] ??= MediaIndexCache().._client = client;

  static RoomMediaIndex _indexOf(Room room) => RoomMediaIndex(
    roomId: room.id,
    networkId: NetworkColors.bridgeIdOfRoom(room),
    backend: MatrixRoomMediaBackend(room),
  );

  final int maxIdleRooms;
  final int maxIdleItems;
  final RoomMediaIndex Function(Room room) _create;

  Client? _client;
  StreamSubscription<Event>? _events;
  StreamSubscription<SyncUpdate>? _syncs;

  /// Insertion order is the order of use: the first entry is the one used
  /// longest ago.
  final Map<String, RoomMediaIndex> _indexes = {};
  final Map<RoomMediaIndex, int> _users = {};

  /// How many indexes are held, in use or not.
  int get length => _indexes.length;

  bool contains(String roomId) => _indexes.containsKey(roomId);

  /// The index of [room], made when there is none. Every call is paired
  /// with one of [release].
  RoomMediaIndex acquire(Room room) {
    final index = _indexes.remove(room.id) ?? _create(room);
    _refreshVisibility(room, index);
    _indexes[room.id] = index;
    _users[index] = (_users[index] ?? 0) + 1;
    _listen();
    return index;
  }

  // A local delete takes effect before its sync echo. Check on every open
  // as well as on sync, using the room the caller has now.
  static void _refreshVisibility(Room room, RoomMediaIndex index) {
    final ignored = room.client.ignoredUsers.toSet();
    if (ignored.isEmpty &&
        !room.roomAccountData.containsKey(ChatVisibility.clearedType)) {
      index.setVisibility(null);
      return;
    }
    index.setVisibility(
      (event) => room.hidesHistoryEvent(
        event.senderId,
        event.eventId,
        DateTime.fromMillisecondsSinceEpoch(event.timestamp),
        ignoredUsers: ignored,
      ),
    );
  }

  /// Ends one use of [index].
  void release(RoomMediaIndex index) {
    final users = (_users[index] ?? 1) - 1;
    if (users > 0) {
      _users[index] = users;
      return;
    }
    _users.remove(index);
    // Not the cached index of its room any more (see [invalidate]).
    if (!identical(_indexes[index.roomId], index)) return;
    // Newest use first: indexes are kept until a limit is reached, and
    // every one after that is dropped.
    final idle = [
      for (final cached in _indexes.values)
        if (!_users.containsKey(cached)) cached,
    ].reversed;
    var rooms = 0;
    var items = 0;
    for (final cached in idle) {
      rooms++;
      items += cached.itemCount;
      if (rooms > maxIdleRooms || items > maxIdleItems) {
        _indexes.remove(cached.roomId);
      }
    }
    if (_indexes.isEmpty) _stopListening();
  }

  /// Forgets the index of [roomId], so the next use reads the room again.
  /// Sources that hold the index keep it.
  void invalidate(String roomId) {
    _indexes.remove(roomId);
    if (_indexes.isEmpty) _stopListening();
  }

  void _listen() {
    final client = _client;
    if (client == null || _events != null) return;
    _events = client.onTimelineEvent.stream.listen(handleEvent);
    _syncs = client.onSync.stream.listen((sync) {
      final joined = sync.rooms?.join;
      final ignoredChanged =
          sync.accountData?.any((data) => data.type == 'm.ignored_user_list') ??
          false;
      for (final index in _indexes.values.toList()) {
        final data = joined?[index.roomId]?.accountData;
        if (!ignoredChanged &&
            !(data?.any((event) => event.type == ChatVisibility.clearedType) ??
                false)) {
          continue;
        }
        final room = client.getRoomById(index.roomId);
        if (room != null) _refreshVisibility(room, index);
      }
      for (final MapEntry(key: roomId, value: update)
          in (joined ?? const <String, JoinedRoomUpdate>{}).entries) {
        if (update.timeline?.limited ?? false) handleGap(roomId);
      }
    });
  }

  void _stopListening() {
    _events?.cancel();
    _syncs?.cancel();
    _events = null;
    _syncs = null;
  }

  /// A message, or the deletion of one, arrived for a room.
  void handleEvent(Event event) {
    final index = _indexes[event.roomId];
    if (index == null) return;
    if (event.type == EventTypes.Redaction) {
      // Room version 11 moved the ID of the deleted event into the content.
      final redacts = event.redacts ?? event.content['redacts'];
      if (redacts is String) index.remove(redacts);
      return;
    }
    if (event.type != EventTypes.Message || event.redacted) return;
    if (!event.status.isSent) return;
    index.addLive(
      RawMediaEvent(
        eventId: event.eventId,
        senderId: event.senderId,
        timestamp: event.originServerTs.millisecondsSinceEpoch,
        content: event.content,
      ),
    );
  }

  /// The server left events out between what the device had of [roomId]
  /// and what it sent now. The index never saw them, so it is not kept.
  void handleGap(String roomId) => invalidate(roomId);
}
