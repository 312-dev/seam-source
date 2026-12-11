// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:matrix/matrix.dart';

import 'inbound.dart';
import 'send_choices.dart';

/// Why a chat sends from the address it does.
enum SendFromReason {
  /// The address the other person last wrote to.
  addressed,

  /// An address someone chose (see [HandleChooser]).
  chosen,

  /// The account's default address, as nothing else says which.
  byDefault,

  /// An SMS chat, which sends from the address the account prefers and
  /// cannot change it.
  sms,

  /// Not said, or a value this build does not know.
  unknown,
}

/// Who chose the address a chat sends from.
enum HandleChooser {
  /// A client such as Seam, or a bridge command.
  client,

  /// The user's own iPhone or Mac, seen from a message sent there.
  appleDevice,

  /// Fastmail itself, where the user sent from another of their addresses.
  fastmail,

  /// Nobody, or a value this build does not know.
  unknown,
}

/// What a chat says about the user's addresses (handles: a `tel:` phone
/// number or a `mailto:` email address), as its bridge publishes it under
/// its [HandlesContract]. An address it has not seen is null.
class HandleState {
  /// The user's address the next message goes out from.
  final String? sendFrom;
  final SendFromReason reason;

  /// Who chose [sendFrom], when [reason] is [SendFromReason.chosen].
  final HandleChooser chosenBy;

  /// The user's address the other person last wrote to.
  final String? addressed;

  /// The other person's address they last wrote from.
  final String? theirAddress;

  /// The user's addresses the chat can send from.
  final List<String> available;

  /// Wildcard addresses as `mailto:*@domain`: any address at the domain
  /// can send, the user typing the part before the "@" (see
  /// [patternDomain]). Fastmail has them; iMessage never does.
  final List<String> patterns;

  /// Whether the address can be switched: false for iMessage's SMS chats
  /// and groups.
  final bool changeable;

  /// Whether the chat is an SMS chat.
  final bool sms;

  const HandleState({
    this.sendFrom,
    this.reason = SendFromReason.unknown,
    this.chosenBy = HandleChooser.unknown,
    this.addressed,
    this.theirAddress,
    this.available = const [],
    this.patterns = const [],
    this.changeable = false,
    this.sms = false,
  });

  /// Whether the address follows the one the other person writes to, rather
  /// than one someone chose: the "Automatic" choice.
  bool get automatic => reason != SendFromReason.chosen;

  @override
  String toString() =>
      'HandleState(send: $sendFrom, reason: ${reason.name}, '
      'chosenBy: ${chosenBy.name}, addressed: $addressed, '
      'changeable: $changeable)';
}

/// Why the bridge did not read or switch the address a chat sends from.
enum SendFromFailure {
  /// The address is not one the account can send from (400).
  refused,

  /// The bridge does not know the chat (404).
  unknownChat,

  /// The chat cannot change its address: an iMessage SMS chat or group
  /// (409).
  notChangeable,

  /// The bridge is not connected to its network, or has not loaded the
  /// account's addresses yet (503).
  notConnected,

  /// The bridge answered, but the chat still sends from another address.
  notApplied,

  /// Anything else: no answer, or another error.
  other,
}

class SendFromException implements Exception {
  final SendFromFailure failure;

  /// The bridge's own message, when it gave one.
  final String? reason;

  const SendFromException(this.failure, [this.reason]);

  @override
  String toString() => 'SendFromException(${failure.name}, $reason)';
}

/// One bridge's contract for the address its chats send from: the state
/// event it publishes and how its content reads. Each bridge's is a file of
/// its own (`imessage_handles_contract.dart`,
/// `fastmail_handles_contract.dart`) holding every name it defines;
/// `bridge_handle_source.dart` picks a chat's by its bridge and asks the
/// bridge's `send_handle` endpoint, which every contract shares.
abstract class HandlesContract {
  const HandlesContract();

  /// The bridge's name on the provisioning proxy.
  String get bridgeName;

  /// The handles state event's type; its state key is "".
  String get stateType;

  /// Whether [room] has an address to send from that can be shown and
  /// switched under this contract.
  bool appliesTo(Room room);

  /// Reads the content of a handles state event, or of the endpoint's
  /// answer.
  HandleState fromContent(Map<String, Object?> content);
}

/// Where Seam learns a chat's addresses and switches the one it sends
/// from. The bridges' state and endpoints are read in
/// `bridge_handle_source.dart`; tests use a fake.
abstract class HandleSource {
  /// What [room]'s bridge last said about its addresses, from its state
  /// event or an answer since; null when it has said nothing yet.
  HandleState? stateOf(Room room);

  /// Asks the bridge for [room]'s addresses, for a chat whose state event
  /// has not come yet. Throws a [SendFromException] when it cannot tell.
  Future<HandleState> fetch(Room room);

  /// Makes [room] send from [address], or with null from the address the
  /// other person writes to ("Automatic"), and returns the chat's state
  /// after the change. Throws a [SendFromException] when the bridge does
  /// not switch.
  Future<HandleState> setSendFrom(Room room, String? address);
}

/// The kind of address a handle is.
enum HandleKind { phone, email }

/// The kind of [handle], or null for neither a `tel:` nor a `mailto:` URI.
HandleKind? handleKindOf(String handle) {
  final lower = handle.toLowerCase();
  if (lower.startsWith('tel:')) return HandleKind.phone;
  if (lower.startsWith('mailto:')) return HandleKind.email;
  return null;
}

const _patternPrefix = 'mailto:*@';

/// The domain of the wildcard address [pattern] (`mailto:*@312.dev` gives
/// `312.dev`), or null when it is not one.
String? patternDomain(String pattern) {
  if (!pattern.toLowerCase().startsWith(_patternPrefix)) return null;
  final domain = pattern.substring(_patternPrefix.length);
  return domain.isEmpty || domain.contains('@') ? null : domain;
}

/// The address [name] at [pattern]'s domain, as a `mailto:` URI, or null
/// when [name], trimmed, is empty or holds an "@" or a space.
String? addressAtPattern(String pattern, String name) {
  final domain = patternDomain(pattern);
  final local = name.trim();
  if (domain == null || local.isEmpty || RegExp(r'[@\s]').hasMatch(local)) {
    return null;
  }
  return 'mailto:$local@$domain';
}

/// [handle] in the form compared: an email address lower-cased, a phone
/// number as E.164 when it reads as one.
String _comparable(String handle) => switch (handleKindOf(handle)) {
  HandleKind.email => handle.toLowerCase(),
  HandleKind.phone => normalizePhone(handle.substring(4)) ?? handle,
  null => handle,
};

/// Whether [a] and [b] are the same address.
bool sameHandle(String a, String b) => _comparable(a) == _comparable(b);

/// [handle] as Seam shows it: an email address as written, a phone number
/// as the app shows numbers elsewhere ([formatPhoneForDisplay] for
/// [region], "(404) 555-0112" at home), its spaces no-break ones so a line
/// never breaks inside it.
String displayHandle(String handle, {String? region}) {
  switch (handleKindOf(handle)) {
    case HandleKind.email:
      return handle.substring('mailto:'.length);
    case HandleKind.phone:
      final number = handle.substring('tel:'.length);
      final e164 = normalizePhone(number);
      return e164 == null
          ? number
          : formatPhoneForDisplay(e164, region: region).replaceAll(' ', ' ');
    case null:
      return handle;
  }
}

/// The address warning's question: the other person wrote to [addressed],
/// and the message would go out from [send].
class AddressWarning {
  final String addressed;
  final String send;

  const AddressWarning({required this.addressed, required this.send});
}

/// Whether a message about to go out with [state] should first ask: the
/// chat would send from another address than the one the other person last
/// wrote to, that address was not chosen on purpose, and it can be
/// switched. The bridge says a client chose it ([HandleChooser.client]);
/// [choice] is Seam's own note of the address the user kept here, and
/// stands until the other person writes ([inbound], their newest message in
/// the chat). Unknown addresses and SMS chats never warn, and the send
/// path asks only about one-to-one chats, so groups never do.
AddressWarning? addressWarningFor(
  HandleState? state, {
  OnPurposeChoice? choice,
  InboundMessage? inbound,
}) {
  final addressed = state?.addressed;
  final send = state?.sendFrom;
  if (state == null || addressed == null || send == null) return null;
  if (!state.changeable) return null;
  if (sameHandle(addressed, send)) return null;
  if (state.chosenBy == HandleChooser.client) return null;
  if (choice != null &&
      sameHandle(choice.value, send) &&
      !choice.clearedBy(inbound)) {
    return null;
  }
  return AddressWarning(addressed: addressed, send: send);
}
