// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/pages/chat_list/room_updates_builder.dart';
import 'package:fluffychat/pages/chat_list/start_chat_fab.dart';
import 'package:fluffychat/widgets/layouts/below_banner.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_body.dart';

class ChatListView extends StatelessWidget {
  final ChatListController controller;

  const ChatListView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final selectionToolbar =
        controller.selectionMode && controller.titleBarSearch != null;
    return PopScope(
      canPop:
          !controller.selectionMode &&
          !controller.isSearchMode &&
          controller.activeSpaceId == null &&
          controller.openCategory == null,
      onPopInvokedWithResult: (pop, _) {
        if (pop) return;
        if (controller.selectionMode) {
          controller.clearSelection();
          return;
        }
        if (controller.openCategory != null) {
          controller.openChatCategory(null);
          return;
        }
        if (controller.activeSpaceId != null) {
          controller.clearActiveSpace();
          return;
        }
        if (controller.isSearchMode) {
          controller.cancelSearch();
          return;
        }
      },
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: FocusManager.instance.primaryFocus?.unfocus,
              excludeFromSemantics: true,
              behavior: HitTestBehavior.translucent,
              child: BelowBanner(
                body: Material(child: ChatListViewBody(controller)),
                builder: (body) => Scaffold(
                  body: body,
                  // Under the app-drawn title bar a selection's controls float
                  // at the bottom middle of the list, in New chat's place.
                  floatingActionButtonLocation: selectionToolbar
                      ? FloatingActionButtonLocation.centerFloat
                      : null,
                  // Floats at the bottom right of the chat list in every
                  // layout.
                  floatingActionButton: selectionToolbar
                      ? RoomUpdatesBuilder(
                          client: Matrix.of(context).client,
                          builder: (context) =>
                              ChatListSelectionToolbar(controller: controller),
                        )
                      : !controller.isSearchMode &&
                            controller.activeSpaceId == null
                      // Always the compact button, so it stays clear of the
                      // unread chip in the middle of the bottom edge.
                      ? const StartChatFab()
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
