// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:matrix/matrix.dart';

import 'send_router.dart';

extension RoutedEvent on Event {
  /// The room to send [action] on this message to. An action on a message
  /// (reaction, redaction, edit, reply) always goes to the room the message
  /// is in, from the account that sees it there, whichever network a merged
  /// contact sends new messages on (see [SendRouter]). Message widgets have
  /// no router at hand and call this instead of picking a room themselves.
  Room roomFor(SendAction action) {
    assert(action.actsOnEvent, '$action does not act on a message');
    return room;
  }
}
