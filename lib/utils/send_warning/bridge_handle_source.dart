// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:matrix/matrix.dart';

import 'fastmail_handles_contract.dart';
import 'handles.dart';
import 'imessage_handles_contract.dart';

/// The `send_handle` endpoint's path under each bridge's provisioning API,
/// the room ID after it, and the state key of every contract's event.
const _api = ['v3'];
const _sendHandle = 'send_handle';
const _stateKey = '';

/// The bridges that publish the address a chat sends from, each with its
/// contract.
const List<HandlesContract> handlesContracts = [
  imessageHandles,
  fastmailHandles,
];

/// The contract of [room]'s bridge when that bridge has an address to send
/// from that Seam can show and switch in [room], else null: an iMessage
/// direct chat, or any Fastmail chat.
HandlesContract? handlesContractOf(Room room) {
  for (final contract in handlesContracts) {
    if (contract.appliesTo(room)) return contract;
  }
  return null;
}

/// The handles of the chats of every bridge in [handlesContracts], read
/// from each bridge's state and endpoint and switched through it, by the
/// contract of the chat's bridge ([handlesContractOf]).
class BridgeHandleSource implements HandleSource {
  /// Null while the client is not logged in, which reads state but cannot
  /// ask the bridge.
  final BridgeProvisioning? api;

  BridgeHandleSource(this.api);

  /// The state the endpoint answered with, by room, with the state event the
  /// room had when it was asked. Until the event changes, that answer is
  /// the newer one.
  final _answers = <String, (StrippedStateEvent?, HandleState)>{};

  static final Expando<BridgeHandleSource> _sources = Expando();

  /// The source for [client], made again when its login changes.
  static BridgeHandleSource forClient(Client client) {
    final homeserver = client.homeserver;
    final accessToken = client.accessToken;
    final userId = client.userID;
    final known = _sources[client];
    if (known != null &&
        known.api?.accessToken == accessToken &&
        known.api?.homeserver == homeserver) {
      return known;
    }
    return _sources[client] = BridgeHandleSource(
      homeserver == null || accessToken == null || userId == null
          ? null
          : BridgeProvisioning(
              httpClient: client.httpClient,
              homeserver: homeserver,
              accessToken: accessToken,
              userId: userId,
            ),
    );
  }

  /// [room]'s handles state, when its bridge bot sent it under its
  /// bridge's contract. An event from anyone else, or a room whose bridge
  /// bot is not known, is ignored. After the endpoint answered, its answer
  /// stands until the event changes.
  @override
  HandleState? stateOf(Room room) {
    final contract = handlesContractOf(room);
    if (contract == null) return null;
    final event = room.getState(contract.stateType, _stateKey);
    final answered = _answers[room.id];
    if (answered != null && identical(answered.$1, event)) return answered.$2;
    if (event == null) return null;
    final bot =
        RoomBridge.fromState(room)?.bot ??
        MatrixFeatures.startedFor(room.client)?.bridgeOf(room)?.bot;
    if (bot == null || event.senderId != bot) return null;
    return contract.fromContent(event.content);
  }

  Future<HandleState> _ask(Room room, String method, {Object? body}) async {
    final api = this.api;
    final contract = handlesContractOf(room);
    if (api == null || contract == null) {
      throw const SendFromException(SendFromFailure.other);
    }
    final before = room.getState(contract.stateType, _stateKey);
    final Map<String, Object?> json;
    try {
      json = await api.request(
        contract.bridgeName,
        method,
        api: _api,
        path: [_sendHandle, room.id],
        body: body,
      );
    } on BridgeProvisioningException catch (e) {
      throw SendFromException(switch (e.statusCode) {
        400 => SendFromFailure.refused,
        404 => SendFromFailure.unknownChat,
        409 => SendFromFailure.notChangeable,
        503 => SendFromFailure.notConnected,
        _ => SendFromFailure.other,
      }, e.error ?? e.errcode);
    }
    final state = contract.fromContent(json);
    _answers[room.id] = (before, state);
    return state;
  }

  @override
  Future<HandleState> fetch(Room room) => _ask(room, 'GET');

  /// Asks the bridge to send from [address] in [room] (null: from the one
  /// the other person writes to) and returns the state it answers with.
  /// The bridge stores the choice before it answers and reads it for each
  /// message as it arrives, so a message sent after the answer goes out
  /// from the new address whether or not the changed state event has
  /// synced yet; [stateOf] gives the answer until it has. A chat that
  /// cannot change its address (409, iMessage only) is asked again, so
  /// that [stateOf] says so.
  @override
  Future<HandleState> setSendFrom(Room room, String? address) async {
    final HandleState state;
    try {
      state = await _ask(room, 'PUT', body: {'send_from': address});
    } on SendFromException catch (e) {
      if (e.failure == SendFromFailure.notChangeable) {
        try {
          await fetch(room);
        } on SendFromException catch (_) {}
      }
      rethrow;
    }
    final now = state.sendFrom;
    if (address != null && (now == null || !sameHandle(now, address))) {
      throw SendFromException(SendFromFailure.notApplied, now);
    }
    return state;
  }
}
