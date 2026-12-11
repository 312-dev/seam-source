// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/header_menu.dart';
import 'package:fluffychat/pages/chat_list/network_menu.dart';
import 'package:fluffychat/pages/chat_list/unread_bubble.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/network_icons.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The network the chat list is narrowed to, if any: the space open (from
/// a link), else the network picked in the menu.
Room? _network(ChatListController controller) {
  final id = controller.activeSpaceId ?? controller.sourceSpaceId;
  if (id == null) return null;
  return Matrix.of(controller.context).client.getRoomById(id);
}

/// What the chat list shows, as its title says it: "All chats", a filter
/// ("Unread", "Groups", "People" or a tag), a network's name (also inside
/// a space opened from a link, as Google Messages and iMessage title
/// their folders), or a filter and a network together ("Unread ·
/// WhatsApp").
String chatFilterLabel(BuildContext context, ChatListController controller) {
  final l10n = L10n.of(context);
  final filter = controller.activeFilter;
  final network = _network(controller);
  final parts = [
    if (filter == ActiveFilter.tag)
      controller.activeTag!.replaceFirst('u.', '')
    else if (filter != ActiveFilter.allChats)
      filter.toLocalizedString(context),
    if (network != null) network.chatDisplayname(MatrixLocals(l10n)),
  ];
  return parts.isEmpty ? l10n.allChats : parts.join(' · ');
}

/// Opens the chat filter menu under [anchor]: All chats, Unread, Groups and
/// People, then the networks (the spaces, which for bridged networks are
/// the networks themselves) and the user's tags. The kind of chat and the
/// network combine, as each narrows the list on its own; the active ones
/// carry a check, and picking a checked one again clears it. Inside a space
/// (opened from a link), a network switches to that space and All chats
/// leaves it.
///
/// All chats and each network show how many of their chats are unread, in
/// the chat list's own unread badge ([UnreadBubble.count]), and nothing at
/// 0. Each network has a more button, and a right click on its row, that
/// opens its own menu beside the row ([showNetworkMenu]).
///
/// Then come the actions: Discover for a Matrix space (its room
/// directory); Archived, while any chat is archived, which opens the
/// Archived page and shows how many chats are archived as a plain number;
/// and Mark all as read for the chats of the network shown, or all chats,
/// which stays in the menu, disabled, while none of them is unread. Last,
/// after a divider, New space, where spaces are in use.
///
/// Called while any header menu is open, it closes that menu instead (see
/// [HeaderMenu]), so a second click on the title closes its menu.
Future<void> showChatFilterMenu(
  BuildContext anchor,
  ChatListController controller,
) async {
  final l10n = L10n.of(anchor);
  final theme = Theme.of(anchor);
  final locals = MatrixLocals(l10n);
  final client = Matrix.of(controller.context).client;
  // The menu opens in the chat list's navigator, which the Windows title
  // bar sits outside of, so the anchor is placed through global positions.
  final navigator = Navigator.of(controller.context);
  final box = anchor.findRenderObject()! as RenderBox;
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final origin = overlay.globalToLocal(
    box.localToGlobal(Offset(0, box.size.height + 4)),
  );
  final filter = controller.activeFilter;
  final network = _network(controller);
  final networks = controller.spaces;
  final inSpace = controller.activeSpaceId != null;
  final spaces = MatrixFeatures.forClient(
    client,
  ).isRelevant(MatrixFeature.spaces);
  final discover = inSpace && spaces;
  final tags = controller.roomTags.keys.toList();
  final archived = controller.archivedChats.length;

  PopupMenuEntry<String> heading(String text) => PopupMenuItem(
    enabled: false,
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Text(
      text,
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    ),
  );

  final picked = await HeaderMenu.show(
    anchor: chatFilterMenuAnchor(controller),
    navigator: navigator,
    showMenu: () => showMenu<String>(
      context: navigator.context,
      position: RelativeRect.fromLTRB(
        origin.dx,
        origin.dy,
        overlay.size.width - origin.dx,
        0,
      ),
      // Material menu metrics: rows on MenuRows, and a width that follows
      // the longest row between 112 and 280.
      constraints: const BoxConstraints(minWidth: 112, maxWidth: 280),
      items: [
        chatMenuItem(
          value: 'filter:${ActiveFilter.allChats.name}',
          leading: const Icon(Icons.forum_outlined),
          label: l10n.allChats,
          checked: filter == ActiveFilter.allChats && network == null,
          count: controller.unreadChats().length,
        ),
        for (final (kind, icon) in [
          (ActiveFilter.unread, Icons.mark_chat_unread_outlined),
          (ActiveFilter.groups, Icons.group_outlined),
          (ActiveFilter.messages, Icons.person_outlined),
        ])
          chatMenuItem(
            value: 'filter:${kind.name}',
            leading: Icon(icon),
            label: kind.toLocalizedString(anchor),
            checked: filter == kind,
          ),
        if (networks.isNotEmpty) ...[
          const PopupMenuDivider(),
          heading(l10n.networks),
          for (final space in networks)
            chatMenuItem(
              value: 'network:${space.id}',
              leading: _networkAvatar(space, locals),
              label: space.chatDisplayname(locals),
              checked: space.id == network?.id,
              count: controller.unreadChats(space).length,
              onMenu: (context, row) =>
                  _openNetworkMenu(context, row, controller, space),
            ),
        ],
        if (tags.isNotEmpty) ...[
          const PopupMenuDivider(),
          heading(l10n.chatFilterTags),
          for (final tag in tags)
            chatMenuItem(
              value: 'tag:$tag',
              leading: const Icon(Icons.label_outlined),
              label: tag.replaceFirst('u.', ''),
              checked:
                  filter == ActiveFilter.tag && controller.activeTag == tag,
            ),
        ],
        const PopupMenuDivider(),
        if (discover)
          chatMenuItem(
            value: 'action:discover',
            leading: const Icon(Icons.explore_outlined),
            label: l10n.discover,
            checked: false,
          ),
        if (archived > 0)
          chatMenuItem(
            value: 'action:archived',
            leading: const Icon(Icons.archive_outlined),
            label: l10n.archived,
            checked: false,
            count: archived,
            plainCount: true,
          ),
        chatMenuItem(
          value: 'action:markAllRead',
          leading: const Icon(Icons.mark_chat_read_outlined),
          label: l10n.markAllAsRead,
          checked: false,
          enabled: controller.unreadChats(network).isNotEmpty,
        ),
        if (spaces) ...[
          const PopupMenuDivider(),
          chatMenuItem(
            value: 'action:newSpace',
            leading: const Icon(Icons.add),
            label: l10n.createNewSpace,
            checked: false,
          ),
        ],
      ],
    ),
  );
  if (picked == null || !controller.mounted) return;
  final separator = picked.indexOf(':');
  final kind = picked.substring(0, separator);
  final value = picked.substring(separator + 1);
  switch (kind) {
    case 'filter':
      final chosen = ActiveFilter.values.byName(value);
      if (chosen == ActiveFilter.allChats) {
        controller.setActiveFilter(ActiveFilter.allChats, null);
        controller.setSourceSpace(null);
        if (inSpace) controller.clearActiveSpace();
      } else {
        controller.setActiveFilter(
          chosen == filter ? ActiveFilter.allChats : chosen,
          null,
        );
      }
    case 'network' when inSpace:
      if (value == network?.id) {
        controller.clearActiveSpace();
      } else {
        await controller.setActiveSpace(value);
      }
    case 'network':
      controller.setSourceSpace(
        value == network?.id ? null : client.getRoomById(value)?.id,
      );
    case 'action' when value == 'discover':
      controller.setSpaceDirectoryOpen(true);
    case 'action' when value == 'newSpace':
      controller.context.go('/rooms/newspace');
    case 'action' when value == 'archived':
      controller.context.go('/rooms/archived');
    case 'action':
      await controller.markAllAsRead(network);
    case 'tag':
      if (filter == ActiveFilter.tag && controller.activeTag == value) {
        controller.setActiveFilter(ActiveFilter.allChats, null);
      } else {
        controller.setActiveFilter(ActiveFilter.tag, value);
      }
  }
}

/// A row of the chat list's menus, sized as a [menuRow]: [leading] in the
/// icon's place, [label], then [count] (none at 0 or null), and a check
/// while [checked]. The count is in the chat list's unread badge, or with
/// [plainCount] a plain number in the label large style and the on surface
/// variant color, for a count that is not of unread chats.
///
/// The row ends 12 dp from the menu's edge, the baseline menu's side
/// padding ([MenuRows.padding]), at whatever comes last: the check on the
/// checked row, 8 dp after the count, else the count. Nothing holds space
/// for a check or a more button a row does not have.
///
/// With [onMenu] the row ends in a more button that opens its menu, also
/// opened by a right click on the row. It is Material's extra small icon
/// button, a 32 dp circle with its 20 dp icon 6 dp in from each side, so
/// its state layer stays centred on the icon and inside the menu. It sits
/// right after the count (or the check), at the start of a 40 dp wide
/// target that runs into the side padding to the menu's edge: its icon
/// ends 14 dp from the edge, its circle 8 dp. It has no tooltip, which
/// would cover a neighbouring row and run past the menu's edge; a screen
/// reader hears it as a More options button.
PopupMenuItem<String> chatMenuItem({
  required String value,
  required Widget leading,
  required String label,
  required bool checked,
  bool enabled = true,
  int? count,
  bool plainCount = false,
  void Function(BuildContext context, RenderBox row)? onMenu,
}) => PopupMenuItem(
  value: value,
  enabled: enabled,
  height: MenuRows.height,
  padding: onMenu == null
      ? MenuRows.padding
      : EdgeInsets.only(left: MenuRows.padding.left),
  child: Builder(
    builder: (context) {
      void menu() => onMenu!(context, context.findRenderObject()! as RenderBox);
      final theme = Theme.of(context);
      final trailing = [
        if (count != null && count > 0)
          plainCount
              ? Text(
                  '$count',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : UnreadBubble.count(count),
        if (checked) ...[
          if (count != null && count > 0) const SizedBox(width: 8),
          const Icon(Icons.check, size: 20),
        ],
        if (onMenu != null)
          // The 40 dp target; a tap past the button's circle, toward the
          // menu's edge, opens the menu too.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: menu,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                // Named for a screen reader only: a tooltip would cover the
                // row above or below and run past the menu's edge.
                child: Semantics(
                  label: L10n.of(context).moreOptions,
                  button: true,
                  child: IconButton(
                    iconSize: 20,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    // The circle is the button itself, with no 48 dp tap
                    // target around it to move it off the icon.
                    style: const ButtonStyle(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.more_vert),
                    onPressed: menu,
                  ),
                ),
              ),
            ),
          ),
      ];
      final content = Semantics(
        selected: checked,
        child: MenuRowContent(
          leading: leading,
          label: label,
          trailing: trailing.isEmpty
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: trailing),
        ),
      );
      if (onMenu == null) return content;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (_) => menu(),
        child: content,
      );
    },
  ),
);

/// Opens [space]'s menu beside [row] of the open chat filter menu. What is
/// picked there closes both menus first.
Future<void> _openNetworkMenu(
  BuildContext context,
  RenderBox row,
  ChatListController controller,
  Room space,
) async {
  final filterMenu = Navigator.of(context);
  final action = await showNetworkMenu(context, controller, space, row);
  if (action == null) return;
  filterMenu.pop();
  await action();
}

/// The [HeaderMenu] anchor of the chat filter menu of [controller]'s list.
Object chatFilterMenuAnchor(ChatListController controller) =>
    (ChatFilterButton, controller);

Widget _networkAvatar(Room space, MatrixLocals locals) => Avatar(
  mxContent: space.avatar,
  icon: NetworkIcons.forSpace(space),
  name: space.chatDisplayname(locals),
  size: MenuRows.iconSize,
  borderRadius: BorderRadius.circular(MenuRows.iconSize / 4),
);

/// The chat list's title as a dropdown: what the list shows (see
/// [chatFilterLabel]) and an arrow, opening [showChatFilterMenu] on a tap,
/// or on Enter or Space once focused, and closing it on another tap. The
/// arrow turns over while the menu is open. A screen reader hears it as a
/// button, "Filter chats, All chats selected".
class ChatFilterButton extends StatelessWidget {
  final ChatListController controller;

  /// The title's text style; the theme's large title when null.
  final TextStyle? style;

  /// The widest the button grows; a longer label is cut short.
  final double maxWidth;

  /// What the button reads while nothing is filtered, in place of "All
  /// chats": the desktop title says "Chats". A screen reader still hears
  /// "All chats".
  final String? unfilteredText;

  /// The space before the text, Material's extra small button leading
  /// space. Where the button is placed, it starts this far before the edge
  /// its text lines up with, so the text keeps that edge and the whole
  /// container, which reaches out past it, takes taps.
  static const double leadingSpace = 12;

  const ChatFilterButton({
    required this.controller,
    this.style,
    this.maxWidth = 240,
    this.unfilteredText,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = chatFilterLabel(context, controller);
    final unfiltered =
        controller.activeFilter == ActiveFilter.allChats &&
        label == L10n.of(context).allChats;
    final text = unfiltered ? unfilteredText ?? label : label;
    final textStyle = style ?? theme.textTheme.titleLarge;
    // One node: this label, with the InkWell's tap and focus.
    return Semantics(
      button: true,
      label: L10n.of(context).filterChatsSelected(label),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: InkWell(
          // Spaced and shaped as Material's extra small button: 12 dp
          // before the text and after the arrow, 4 dp between them, and a
          // full round shape.
          customBorder: const StadiumBorder(),
          onTap: () => showChatFilterMenu(context, controller),
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                ChatFilterButton.leadingSpace,
                4,
                12,
                4,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      text,
                      style: textStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ValueListenableBuilder(
                    valueListenable: HeaderMenu.open,
                    builder: (context, _, arrow) => AnimatedRotation(
                      turns: HeaderMenu.isOpen(chatFilterMenuAnchor(controller))
                          ? 0.5
                          : 0,
                      // Material's short standard motion: 200 ms, eased
                      // in and out on the emphasized curve.
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      curve: Curves.easeInOutCubicEmphasized,
                      child: arrow,
                    ),
                    child: Icon(
                      Icons.arrow_drop_down,
                      color: textStyle?.color ?? theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
