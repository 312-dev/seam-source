// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_view.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/thread_reply_parts.dart';
import 'package:fluffychat/pages/chat/message_context_menu.dart';
import 'package:fluffychat/utils/imessage_threads.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// An iMessage thread open over its chat, as Messages shows one: the chat
/// stays where it is, blurred under a veil (see [backdropBlur]), and the
/// thread's messages float over it in time order, with the chat's composer
/// at its place under them, replying in the thread (see
/// [ChatController.replyTarget]).
///
/// A route, so a tap on the backdrop, Escape and Android's back close it.
class IMessageThreadRoute extends PopupRoute<void> {
  /// The blur of the chat behind the thread, by the theme's brightness.
  ///
  /// Material's scrim is the scrim colour at 32%, the lift scrim of the
  /// message menu and the chat's peek ([FluffyThemes.liftScrimOpacity]).
  /// Under a thread that shows the chat's bubbles and avatars right beside
  /// the thread's own, hard to tell apart. In a light theme the chat stays
  /// in sight, softly blurred and dimmed, under the surface colour at
  /// [lightSurfaceOpacity] and the scrim colour at [lightScrimOpacity]: the
  /// thread reads as a layer above it. In a dark theme a dimmed chat
  /// barely differs from the dark surface, so it is blurred away under the
  /// surface colour at [darkSurfaceOpacity], a faint hint of itself.
  static double backdropBlur(Brightness brightness) =>
      brightness == Brightness.light ? 10 : 40;

  static const double lightSurfaceOpacity = 0.45;
  static const double lightScrimOpacity = 0.12;
  static const double darkSurfaceOpacity = 0.9;

  final ChatController chat;
  final Event root;

  /// The chat's pane below its top bar, where the backdrop starts and the
  /// messages float, and the composer's pill, both in the coordinates of
  /// the navigator the route is pushed on.
  final Rect pane;
  final Rect composer;

  /// The chat's side keylines, which its rows line up with.
  final double keylineLeft;
  final double keylineRight;

  /// The keyboard's height when the thread opened: the composer keeps its
  /// gap over whatever the keyboard takes now.
  final double viewInsetBottom;

  IMessageThreadRoute({
    required this.chat,
    required this.root,
    required this.pane,
    required this.composer,
    required this.keylineLeft,
    required this.keylineRight,
    required this.viewInsetBottom,
    required this.barrierLabel,
  });

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;

  // The barrier leaves the chat's top bar clear: a click there reaches it
  // (see _ThreadOverlay).
  @override
  Widget buildModalBarrier() => Padding(
    padding: EdgeInsets.only(top: pane.top),
    child: super.buildModalBarrier(),
  );

  // The page draws the backdrop, blur and all; the barrier only takes taps.
  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration => FluffyThemes.animationDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _ThreadOverlay(route: this, animation: animation);
}

class _ThreadOverlay extends StatelessWidget {
  final IMessageThreadRoute route;
  final Animation<double> animation;

  const _ThreadOverlay({required this.route, required this.animation});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    // The route fills its navigator, whose box the pane and composer were
    // measured in. The window can be larger: the app zooms, and a desktop
    // shows the chat in a card beside the chat list.
    builder: (context, constraints) => _build(context, constraints.biggest),
  );

  Widget _build(BuildContext context, Size window) {
    final controller = route.chat;
    final colors = Theme.of(context).colorScheme;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final composerBottom =
        window.height -
        route.composer.bottom -
        route.viewInsetBottom +
        keyboard;
    final fade = CurvedAnimation(
      parent: animation,
      curve: FluffyThemes.animationCurve,
    );
    return Material(
      key: const ValueKey('imessage-thread-overlay'),
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // The backdrop, over the chat's navigator below its top bar (on a
          // desktop the navigator is the card beside the chat list); taps
          // go through to the route's barrier, which closes the thread.
          Positioned(
            left: 0,
            right: 0,
            top: route.pane.top,
            bottom: 0,
            // Clipped, as a backdrop filter blurs all it is not clipped
            // from: the top bar above stays sharp.
            child: IgnorePointer(
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: fade,
                  builder: (context, _) {
                    final blur =
                        IMessageThreadRoute.backdropBlur(colors.brightness) *
                        fade.value;
                    final light = colors.brightness == Brightness.light;
                    return BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                      child: ColoredBox(
                        color: colors.surface.withValues(
                          alpha:
                              (light
                                  ? IMessageThreadRoute.lightSurfaceOpacity
                                  : IMessageThreadRoute.darkSurfaceOpacity) *
                              fade.value,
                        ),
                        child: light
                            ? ColoredBox(
                                color: colors.scrim.withValues(
                                  alpha:
                                      IMessageThreadRoute.lightScrimOpacity *
                                      fade.value,
                                ),
                                child: const SizedBox.expand(),
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          // The chat's pane, measured in this route's own coordinates:
          // the thread's messages float at its foot, just above the
          // composer, which sits exactly where the chat's own sat.
          Positioned(
            left: route.pane.left,
            right: window.width - route.pane.right,
            top: route.pane.top,
            bottom: composerBottom,
            child: Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: route.keylineLeft - Message.rowInset,
                      right: route.keylineRight - Message.rowInset,
                      bottom: 8,
                    ),
                    child: FadeTransition(
                      opacity: fade,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: SingleChildScrollView(
                          reverse: true,
                          child: ListenableBuilder(
                            listenable: controller.changes,
                            builder: (context, _) => _ThreadMessages(route),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(
                    left: route.composer.left - route.pane.left,
                    right: route.pane.right - route.composer.right,
                  ),
                  // The chat's own composer, moved here, so it holds still
                  // while the thread fades in and out. It goes back to the
                  // chat as soon as the thread starts to close.
                  child: ListenableBuilder(
                    listenable: controller.changes,
                    builder: (context, _) =>
                        identical(controller.threadOverlayRoot, route.root)
                        ? ChatComposerArea(controller)
                        : SizedBox(height: route.composer.height),
                  ),
                ),
              ],
            ),
          ),
          // Over the chat's top bar, which stays sharp: a press there
          // closes the thread, and the same click goes on to the bar (the
          // listener is translucent and has nothing under it to take the
          // hit), so its button, title or menu acts on the chat itself.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: route.pane.top,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) {
                if (route.isCurrent) Navigator.of(context).pop();
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The thread's first message and its replies, oldest first, as the chat
/// draws them, without the quotes and links that point to the thread.
class _ThreadMessages extends StatelessWidget {
  final IMessageThreadRoute route;

  const _ThreadMessages(this.route);

  @override
  Widget build(BuildContext context) {
    final controller = route.chat;
    final timeline = controller.timeline;
    if (timeline == null) return const SizedBox.shrink();
    final threads = IMessageThreads.of(timeline);
    final root = threads.eventOf(route.root.eventId) ?? route.root;
    final messages = [root, ...threads.repliesTo(root.eventId)];
    return IMessageThreadScope(
      timeline: timeline,
      onOpen: null,
      inOverlay: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < messages.length; i++)
            Message(
              messages[i],
              key: ValueKey('thread-${messages[i].eventId}'),
              // The timeline's neighbours: the older above, the newer below.
              nextEvent: i > 0 ? messages[i - 1] : null,
              previousEvent: i + 1 < messages.length ? messages[i + 1] : null,
              bigEmojis: controller.bigEmojis,
              onSelect: (_) {},
              onContextMenu: (event, bubble, {bool byKeyboard = false}) =>
                  showMessageContextMenu(
                    controller,
                    event,
                    bubble,
                    byKeyboard: byKeyboard,
                  ),
              onInfoTab: controller.showEventInfo,
              scrollToEventId: (_) {},
              // Every message here already answers the thread.
              onSwipe: () {},
              onEdit: controller.editSelectedEventAction,
              singleSelected: false,
              hideReactionPicker: controller.messageMenuOpen,
              timeline: timeline,
              onMention: () {},
              networkColor: NetworkColors.bubbleColorOf(messages[i].room),
              enterThread: null,
            ),
        ],
      ),
    );
  }
}
