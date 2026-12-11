// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A message the homeserver holds and sends later (MSC4140 delayed events).
class ScheduledMessage {
  final String delayId;
  final String roomId;

  /// What the message says, or null for an encrypted message scheduled on
  /// another device, whose text only that device kept.
  final String? text;
  final DateTime sendAt;

  const ScheduledMessage({
    required this.delayId,
    required this.roomId,
    required this.text,
    required this.sendAt,
  });

  Map<String, Object?> toJson() => {
    'room_id': roomId,
    'text': text,
    'send_at': sendAt.millisecondsSinceEpoch,
  };

  factory ScheduledMessage.fromJson(
    String delayId,
    Map<String, Object?> json,
  ) => ScheduledMessage(
    delayId: delayId,
    roomId: json['room_id'] as String,
    text: json['text'] as String?,
    sendAt: DateTime.fromMillisecondsSinceEpoch(json['send_at'] as int),
  );
}

/// How the homeserver holds messages to send later.
class ScheduleSupport {
  /// The longest it holds one, or null where it does not say.
  final Duration? maxDelay;

  const ScheduleSupport({this.maxDelay});
}

/// The homeserver refused to hold a message that long
/// (`ORG.MATRIX.MSC4140_DELAY_TOO_LARGE`).
class ScheduleDelayTooLargeException implements Exception {
  /// The longest the homeserver holds a message, where it says.
  final Duration? maxDelay;

  const ScheduleDelayTooLargeException(this.maxDelay);

  @override
  String toString() => 'The homeserver cannot hold a message that long';
}

/// The prefix of MSC4140's endpoints for held events.
const _delayedEventsPath =
    '_matrix/client/unstable/org.matrix.msc4140/delayed_events';

/// [ScheduleSupport] by client, asked once: null where the homeserver
/// cannot hold messages.
final _support = Expando<Future<ScheduleSupport?>>('scheduleSupport');

extension ScheduledMessagesExtension on Client {
  /// Encrypted rooms hand the homeserver ciphertext, so the text of each
  /// scheduled message is kept locally to show it again.
  String get _scheduledMessagesKey => 'chat.fluffy.scheduled_messages.$userID';

  /// Whether the homeserver holds messages to send later. A homeserver
  /// without delayed events ignores the delay parameter and sends right
  /// away, so scheduling is only offered when this is true.
  Future<bool> get canScheduleMessages async => await scheduleSupport != null;

  /// How the homeserver holds messages to send later, or null where it
  /// cannot. Synapse advertises delayed events in /capabilities as
  /// `org.matrix.msc4140.delayed_events` with a `max_delay_ms` above zero,
  /// and not in /versions; a homeserver that lists `org.matrix.msc4140` in
  /// /versions' unstable features counts too, with no known limit. Asked
  /// once per client; an answer that failed is asked again next time.
  Future<ScheduleSupport?> get scheduleSupport {
    final known = _support[this];
    if (known != null) return known;
    final asked = _askScheduleSupport();
    _support[this] = asked;
    asked.then((support) {
      if (support == null && identical(_support[this], asked)) {
        // An unsupported answer may be a failed request: ask again later.
        _support[this] = null;
      }
    });
    return asked;
  }

  Future<ScheduleSupport?> _askScheduleSupport() async {
    try {
      final capabilities = await getCapabilities();
      final delayed = capabilities
          .additionalProperties['org.matrix.msc4140.delayed_events'];
      if (delayed is Map) {
        final max = delayed['max_delay_ms'];
        if (max is int && max > 0) {
          return ScheduleSupport(maxDelay: Duration(milliseconds: max));
        }
      }
    } catch (e, s) {
      Logs().w('Unable to read the capabilities for delayed events', e, s);
    }
    try {
      final versions = await getVersions();
      if (versions.unstableFeatures?['org.matrix.msc4140'] == true) {
        return const ScheduleSupport();
      }
    } catch (e, s) {
      Logs().w('Unable to check for delayed event support', e, s);
    }
    return null;
  }

  /// The messages the homeserver still holds, soonest first, with their
  /// text: the text this device kept, or the body of an unencrypted one.
  /// Their times are the homeserver's. Held events that are not messages,
  /// as the state events of calls, are left out.
  Future<List<ScheduledMessage>> scheduledMessages(
    SharedPreferences store, {
    String? roomId,
  }) async {
    final saved = _savedScheduledMessages(store);
    final pending = <ScheduledDelayedEvent>[];
    String? from;
    do {
      final page = await getScheduledDelayedEvents(from: from);
      pending.addAll(page.scheduledEvents);
      from = page.nextBatch;
    } while (from != null);
    final pendingIds = pending.map((e) => e.delayId).toSet();

    // Drop the local text of messages that were sent or cancelled.
    saved.removeWhere((delayId, _) => !pendingIds.contains(delayId));
    await store.setString(_scheduledMessagesKey, jsonEncode(saved));

    return [
      for (final event in pending)
        if (event.stateKey == null &&
            const {
              EventTypes.Message,
              EventTypes.Encrypted,
            }.contains(event.type) &&
            (roomId == null || event.roomId == roomId))
          ScheduledMessage(
            delayId: event.delayId,
            roomId: event.roomId,
            text: switch (saved[event.delayId]) {
              final Map local => local['text'] as String?,
              _ =>
                event.type == EventTypes.Message
                    ? event.content.tryGet<String>('body')
                    : null,
            },
            sendAt: DateTime.fromMillisecondsSinceEpoch(
              event.runningSince + event.delay,
            ),
          ),
    ]..sort((a, b) => a.sendAt.compareTo(b.sendAt));
  }

  Future<void> cancelScheduledMessage(
    SharedPreferences store,
    String delayId,
  ) async {
    await _manageDelayedEvent(delayId, 'cancel');
    await _forgetScheduledMessage(store, delayId);
  }

  Future<void> sendScheduledMessageNow(
    SharedPreferences store,
    String delayId,
  ) async {
    await _manageDelayedEvent(delayId, 'send');
    await _forgetScheduledMessage(store, delayId);
  }

  /// Runs [action] (`cancel`, `send` or `restart`) on the held event
  /// [delayId]: `POST /delayed_events/{delay_id}/{action}` with an empty
  /// body, as Synapse serves it, else the earlier form of MSC4140, `POST
  /// /delayed_events/{delay_id}` with the action in the body, where the
  /// homeserver does not know the first.
  Future<void> _manageDelayedEvent(String delayId, String action) async {
    Future<(http.StreamedResponse, Uint8List)> post(
      String path,
      Map<String, Object?> body,
    ) async {
      final request = http.Request('POST', baseUri!.resolveUri(Uri(path: path)))
        ..headers['authorization'] = 'Bearer ${bearerToken!}'
        ..headers['content-type'] = 'application/json'
        ..bodyBytes = utf8.encode(jsonEncode(body));
      final response = await httpClient.send(request);
      return (response, await response.stream.toBytes());
    }

    final id = Uri.encodeComponent(delayId);
    var (response, body) = await post('$_delayedEventsPath/$id/$action', {});
    if (response.statusCode == 404 || response.statusCode == 405) {
      (response, body) = await post('$_delayedEventsPath/$id', {
        'action': action,
      });
    }
    if (response.statusCode != 200) {
      unexpectedResponse(response, body);
    }
  }

  Map<String, Object?> _savedScheduledMessages(SharedPreferences store) {
    final raw = store.getString(_scheduledMessagesKey);
    if (raw == null) return {};
    return Map<String, Object?>.from(jsonDecode(raw) as Map);
  }

  Future<void> _forgetScheduledMessage(
    SharedPreferences store,
    String delayId,
  ) async {
    final saved = _savedScheduledMessages(store)..remove(delayId);
    await store.setString(_scheduledMessagesKey, jsonEncode(saved));
  }
}

extension ScheduleRoomMessageExtension on Room {
  /// Hands [text] to the homeserver to send into this room at [sendAt], and
  /// returns the scheduled message. In an encrypted room the homeserver
  /// gets ciphertext, and the text is kept on this device.
  ///
  /// Throws [ScheduleDelayTooLargeException] when [sendAt] is further out
  /// than the homeserver holds a message, and throws if the homeserver
  /// replies without a delay ID, which means it sent the message right away
  /// instead of holding it.
  Future<ScheduledMessage> scheduleTextMessage(
    SharedPreferences store,
    String text,
    DateTime sendAt,
  ) async {
    final delay = sendAt.difference(DateTime.now()).inMilliseconds;
    if (delay <= 0) {
      throw ArgumentError.value(sendAt, 'sendAt', 'must be in the future');
    }

    final content = {'msgtype': MessageTypes.Text, 'body': text};
    final payload = encrypted && client.encryptionEnabled
        ? await client.encryption!.encryptGroupMessagePayload(
            id,
            content,
            type: EventTypes.Message,
          )
        : content;
    final type = payload.containsKey('ciphertext')
        ? EventTypes.Encrypted
        : EventTypes.Message;

    final requestUri = Uri(
      path:
          '_matrix/client/v3/rooms/${Uri.encodeComponent(id)}/send/'
          '${Uri.encodeComponent(type)}/'
          '${Uri.encodeComponent(client.generateUniqueTransactionId())}',
      queryParameters: {'org.matrix.msc4140.delay': delay.toString()},
    );
    final request = http.Request('PUT', client.baseUri!.resolveUri(requestUri))
      ..headers['authorization'] = 'Bearer ${client.bearerToken!}'
      ..headers['content-type'] = 'application/json'
      ..bodyBytes = utf8.encode(jsonEncode(payload));
    final response = await client.httpClient.send(request);
    final responseBody = await response.stream.toBytes();
    if (response.statusCode != 200) {
      final error = _errcodeOf(responseBody);
      if (error == 'ORG.MATRIX.MSC4140_DELAY_TOO_LARGE') {
        throw ScheduleDelayTooLargeException(
          (await client.scheduleSupport)?.maxDelay,
        );
      }
      client.unexpectedResponse(response, responseBody);
    }
    final delayId = jsonDecode(utf8.decode(responseBody))['delay_id'];
    if (delayId is! String) {
      throw Exception('The homeserver sent the message instead of holding it');
    }

    final message = ScheduledMessage(
      delayId: delayId,
      roomId: id,
      text: text,
      sendAt: sendAt,
    );
    final saved = client._savedScheduledMessages(store)
      ..[delayId] = message.toJson();
    await store.setString(client._scheduledMessagesKey, jsonEncode(saved));
    return message;
  }
}

String? _errcodeOf(List<int> body) {
  try {
    final json = jsonDecode(utf8.decode(body));
    return json is Map ? json['errcode'] as String? : null;
  } catch (_) {
    return null;
  }
}
