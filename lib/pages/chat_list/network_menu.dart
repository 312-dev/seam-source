// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/push_rule_state_cache.dart';
import 'package:fluffychat/utils/quick_actions.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// What a row of [showNetworkMenu] does, run once the menus are closed.
typedef NetworkAction = Future<void> Function();

/// The width of [showNetworkMenu]'s menu, which is placed before it is
/// laid out.
const double _width = 220;

/// Opens [space]'s menu beside [row], the network's row in the chat filter
/// menu: Mute all chats, or Unmute all chats when every one of them is
/// muted, and Network settings. It opens past the row's end, or before its
/// start where the window has no room there, as Material places a submenu
/// next to its parent item without covering it; on a window too narrow
/// for either, over the row.
///
/// Returns the action picked, for the caller to run after closing the menu
/// the row is in, or null.
Future<NetworkAction?> showNetworkMenu(
  BuildContext context,
  ChatListController controller,
  Room space,
  RenderBox row,
) {
  final l10n = L10n.of(context);
  final client = Matrix.of(controller.context).client;
  final chats = [
    for (final id in roomIdsInSpace(client, space))
      if (client.getRoomById(id) case final room?
          when room.membership == Membership.join)
        room,
  ];
  final unmute = chats.isNotEmpty && chats.every(_isMuted);
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final rect = overlay.globalToLocal(row.localToGlobal(Offset.zero)) & row.size;
  const margin = 8.0;
  final room = overlay.size.width - margin;
  final left = rect.right + _width <= room
      ? rect.right
      : rect.left - _width >= margin
      ? rect.left - _width
      : rect.right - _width;
  return showMenu<NetworkAction>(
    context: context,
    position: RelativeRect.fromLTRB(
      left,
      rect.top,
      overlay.size.width - left - _width,
      overlay.size.height - rect.top,
    ),
    constraints: const BoxConstraints.tightFor(width: _width),
    items: [
      menuRow(
        value: () => _setMuted(controller, chats, !unmute),
        icon: unmute
            ? Icons.notifications_outlined
            : Icons.notifications_off_outlined,
        label: unmute ? l10n.unmuteAllChats : l10n.muteAllChats,
        enabled: chats.isNotEmpty,
      ),
      // A bridge has no settings page of its own in the app, so this is
      // the space's details, which hold its settings.
      menuRow(
        value: () async =>
            controller.context.push('/rooms/${space.id}/details'),
        icon: Icons.settings_outlined,
        label: l10n.networkSettings,
      ),
    ],
  );
}

bool _isMuted(Room room) => room.cachedPushRuleState != PushRuleState.notify;

Future<void> _setMuted(
  ChatListController controller,
  List<Room> chats,
  bool mute,
) {
  final l10n = L10n.of(controller.context);
  return reportQuickActions(
    ScaffoldMessenger.of(controller.context),
    mute ? l10n.couldntMute : l10n.couldntUnmute,
    [
      for (final room in chats)
        if (_isMuted(room) != mute)
          room.setPushRuleStateQuickly(
            mute ? PushRuleState.mentionsOnly : PushRuleState.notify,
          ),
    ],
  );
}
