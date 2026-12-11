// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:html/parser.dart' as html;
import 'package:matrix/matrix.dart';

/// The email bridge's send cooldown, as far as Seam takes part in it.
///
/// A bridge with a cooldown says so in the room state [capabilitiesType]
/// (`{"cooldown": 2, ...}`, a version, 1 or more when it has one), and
/// publishes what it holds back in [pendingType], sent by its bot. The bot
/// marks a waiting email with ⏳, 📤 and ❌ reactions, which Seam shows as
/// any reactions: tapping 📤 or ❌ adds the user's own, which sends or
/// cancels the email. On a cancel the bot posts a notice starting
/// [cancelledNotice] with the email's text in a code block (none when the
/// email was only files), whose Copy button puts the text back into the
/// composer ([cancelledTextOf]).
abstract final class EmailSend {
  static const capabilitiesType = 'net.graysons.email.capabilities';
  static const pendingType = 'net.graysons.email.pending';

  /// How the bot's notice after a cancel starts.
  static const cancelledNotice = 'Cancelled. Not sent.';

  /// Whether the bridge in [room] holds emails back before sending them.
  static bool hasCooldown(Room room) =>
      (room.getState(capabilitiesType)?.content.tryGet<int>('cooldown') ?? 0) >=
      1;

  /// The text of the code block in the bot's notice that an email was
  /// cancelled, or null when [event] is not that notice or the email had
  /// no text.
  static String? cancelledTextOf(Event event) {
    final room = event.room;
    if (!hasCooldown(room)) return null;
    if (event.messageType != MessageTypes.Notice) return null;
    // The bridge's bot, as the room's `m.bridge` state names it. The
    // pending state is no guide: the bridge empties it on a cancel, and a
    // room may have none.
    final bot = RoomBridge.fromState(room)?.bot;
    if (bot == null || event.senderId != bot) return null;
    if (!event.body.startsWith(cancelledNotice)) return null;
    final formatted = event.content.tryGet<String>('formatted_body');
    if (formatted != null) {
      final pre = html.parseFragment(formatted).querySelector('pre');
      return pre?.text.replaceFirst(RegExp(r'\n$'), '');
    }
    // The fence is longer than any run of backticks in the text.
    final fenced = RegExp(
      r'(`{3,})[^\n]*\n([\s\S]*?)\n?\1',
    ).firstMatch(event.body);
    return fenced?.group(2);
  }
}
