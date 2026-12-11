// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// How the iMessage bridge tells Seam which of the user's addresses a chat
/// sends from, and how Seam switches it: the bridge's contract v1
/// (seam-bridges). Every name the contract defines is in this file and
/// nowhere else.
///
/// - Room state `net.graysons.imessage.handles`, state key "", sent by the
///   bridge bot in an iMessage direct chat when what it says changes, read
///   by `BridgeHandleSource.stateOf` (`bridge_handle_source.dart`). A
///   direct chat has none until the first change (a message from the other
///   person or from the user's other devices) or the first message sent
///   from Matrix; groups never have one.
/// - `GET {homeserver}/_matrix/client/unstable/net.graysons.bridge/
///   imessage/v3/send_handle/{roomId}`, the bridge's provisioning
///   `/_matrix/provision/v3/send_handle/{roomId}` through the same proxy
///   and user access token as the rest of [BridgeProvisioning], answers
///   with the same content (`BridgeHandleSource.fetch`).
/// - `PUT` on that path with `{"send_from": "tel:+1..."}`, or
///   `{"send_from": null}` to clear a choice, switches it and answers with
///   the new content (`BridgeHandleSource.setSendFrom`); a chat that
///   cannot change its address answers 409.
library;

import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

import 'handles.dart';

/// The state event's type and state key.
const handlesStateType = 'net.graysons.imessage.handles';
const handlesStateKey = '';

// The content's fields, in the state event and in the endpoint's answers.
const _sendFrom = 'send_from';
const _reason = 'reason';
const _chosenBy = 'chosen_by';
const _addressed = 'addressed';
const _theirAddress = 'their_address';
const _available = 'available';
const _changeable = 'changeable';
const _service = 'service';

// The values of `reason`, `chosen_by` and `service`.
const _reasons = {
  'addressed': SendFromReason.addressed,
  'chosen': SendFromReason.chosen,
  'default': SendFromReason.byDefault,
  'sms': SendFromReason.sms,
};
const _choosers = {
  'client': HandleChooser.client,
  'apple_device': HandleChooser.appleDevice,
};
const _smsService = 'SMS';

/// The bridge's name on the proxy.
const _bridgeName = 'imessage';

/// The bridge's ID for its ghosts, `@imessage_...`, which names the
/// network of a direct chat (see [NetworkColors.bridgeIdOf]).
const _bridgeId = 'imessage';

/// Whether [room] is an iMessage direct chat, the only iMessage chat that
/// has an address to send from that can be shown and switched. An iMessage
/// group always sends from the account's own address, so Seam shows none.
bool isIMessageDirectChat(Room room) =>
    room.isOneToOne && NetworkColors.bridgeIdOf(room) == _bridgeId;

/// Reads the content of a handles state event, or of the endpoint's answer.
HandleState handleStateFromContent(Map<String, Object?> content) {
  String? string(String key) {
    final value = content[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  final available = content[_available];
  final reason = _reasons[content[_reason]] ?? SendFromReason.unknown;
  return HandleState(
    sendFrom: string(_sendFrom),
    reason: reason,
    chosenBy: _choosers[content[_chosenBy]] ?? HandleChooser.unknown,
    addressed: string(_addressed),
    theirAddress: string(_theirAddress),
    available: available is List
        ? available.whereType<String>().toList()
        : const [],
    changeable: content[_changeable] == true,
    sms: content[_service] == _smsService || reason == SendFromReason.sms,
  );
}

/// The iMessage bridge's contract.
class IMessageHandlesContract extends HandlesContract {
  const IMessageHandlesContract();

  @override
  String get bridgeName => _bridgeName;

  @override
  String get stateType => handlesStateType;

  @override
  bool appliesTo(Room room) => isIMessageDirectChat(room);

  @override
  HandleState fromContent(Map<String, Object?> content) =>
      handleStateFromContent(content);
}

const imessageHandles = IMessageHandlesContract();
