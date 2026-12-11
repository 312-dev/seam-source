// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// How the Fastmail bridge tells Seam which of the user's addresses a chat
/// sends from, and how Seam switches it: the iMessage contract v1
/// (`imessage_handles_contract.dart`) as the email bridge adapts it
/// (matrix-email-bridge `docs/design.md`, "Send-from picker"). Every name
/// the contract defines is in this file and nowhere else.
///
/// - Room state `net.graysons.fastmail.handles`, state key "", sent by the
///   bridge bot when what it says changes, in every Fastmail chat, groups
///   included, since an email can go out from any identity.
/// - `GET {homeserver}/_matrix/client/unstable/net.graysons.bridge/
///   fastmail/v3/send_handle/{roomId}` answers with the same content, and
///   `PUT` on it with `{"send_from": "mailto:..."}`, or null to clear the
///   choice, switches it, as for iMessage.
/// - Unlike iMessage: no `service`; `chosen_by` is `client` or `fastmail`
///   (the user sent from another identity in Fastmail itself);
///   `changeable` is always true; `their_address` is null in a group; and
///   never a 409.
/// - `available_patterns` lists wildcard identities as `mailto:*@domain`:
///   any address at that domain can send, the user typing the part before
///   the "@" ([HandleState.patterns]).
library;

import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:matrix/matrix.dart';

import 'handles.dart';

/// The state event's type.
const fastmailHandlesStateType = 'net.graysons.fastmail.handles';

// The content's fields, in the state event and in the endpoint's answers.
const _sendFrom = 'send_from';
const _reason = 'reason';
const _chosenBy = 'chosen_by';
const _addressed = 'addressed';
const _theirAddress = 'their_address';
const _available = 'available';
const _availablePatterns = 'available_patterns';
const _changeable = 'changeable';

// The values of `reason` and `chosen_by`.
const _reasons = {
  'addressed': SendFromReason.addressed,
  'chosen': SendFromReason.chosen,
  'default': SendFromReason.byDefault,
};
const _choosers = {
  'client': HandleChooser.client,
  'fastmail': HandleChooser.fastmail,
};

/// The bridge's name on the proxy, and its ID for its ghosts and bot
/// (`@fastmail_...`, `@fastmailbot`), which name the network of a chat
/// (see [NetworkColors.bridgeIdOfRoom]).
const _bridgeName = 'fastmail';

/// The Fastmail bridge's contract.
class FastmailHandlesContract extends HandlesContract {
  const FastmailHandlesContract();

  @override
  String get bridgeName => _bridgeName;

  @override
  String get stateType => fastmailHandlesStateType;

  /// Every Fastmail chat, a group too, has an address to send from that can
  /// be shown and switched.
  @override
  bool appliesTo(Room room) =>
      NetworkColors.bridgeIdOfRoom(room) == _bridgeName;

  @override
  HandleState fromContent(Map<String, Object?> content) {
    String? string(String key) {
      final value = content[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    List<String> strings(String key) {
      final value = content[key];
      return value is List ? value.whereType<String>().toList() : const [];
    }

    return HandleState(
      sendFrom: string(_sendFrom),
      reason: _reasons[content[_reason]] ?? SendFromReason.unknown,
      chosenBy: _choosers[content[_chosenBy]] ?? HandleChooser.unknown,
      addressed: string(_addressed),
      theirAddress: string(_theirAddress),
      available: strings(_available),
      patterns: strings(_availablePatterns),
      changeable: content[_changeable] == true,
    );
  }
}

const fastmailHandles = FastmailHandlesContract();
