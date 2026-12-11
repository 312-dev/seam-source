// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart';
import 'package:fluffychat/utils/mac_status_item.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

/// The macOS menu bar: the app menu with Settings, a File menu for starting
/// chats, the standard Edit commands, a View menu with the app's zoom
/// ([AppZoomController.step]) and the system's View and Window items.
/// It also starts the menu bar extra ([MacStatusItem]) and handles its New
/// chat and Settings items.
/// A build that updates itself ([SelfUpdater.isAvailable]) also has Check for
/// Updates… under About Seam, where Mac apps keep it.
///
/// [PlatformMenuBar] replaces every menu in `MainMenu.xib`, so the Edit
/// commands are declared here and sent to the focused text field as the same
/// intents its keyboard shortcuts raise.
class MacMenuBar extends StatefulWidget {
  final GoRouter router;
  final Widget child;

  const MacMenuBar({required this.router, required this.child, super.key});

  @override
  State<MacMenuBar> createState() => _MacMenuBarState();
}

class _MacMenuBarState extends State<MacMenuBar> {
  /// The build's updater, once it is known to have one.
  SelfUpdater? _updater;

  GoRouter get router => widget.router;

  @override
  void initState() {
    super.initState();
    SelfUpdater.instance.then((updater) {
      if (mounted && updater.isAvailable) setState(() => _updater = updater);
    });
  }

  /// Shows the menu bar extra ([MacStatusItem]) in the app's language, and
  /// again when the language changes.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final l10n = L10n.of(context);
    final name = AppSettings.applicationName.value;
    MacStatusItem.start(
      labels: MacStatusItemLabels(
        name: name,
        unread: l10n.menuBarUnreadChats(name),
        open: l10n.menuBarOpenApp(name),
        newChat: l10n.newChat,
        settings: '${l10n.settings}…',
        quit: l10n.menuBarQuitApp(name),
      ),
      onAction: (action) => switch (action) {
        'newChat' => router.go('/rooms/newprivatechat'),
        'settings' => router.go('/rooms/settings'),
        _ => null,
      },
    );
  }

  static void _invoke(Intent intent) {
    final context = primaryFocus?.context;
    if (context == null) return;
    Actions.maybeInvoke(context, intent);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final material = MaterialLocalizations.of(context);
    const cause = SelectionChangedCause.keyboard;
    return PlatformMenuBar(
      menus: [
        PlatformMenu(
          // AppKit shows the app's name for the first menu whatever its label.
          label: 'Seam',
          menus: [
            PlatformMenuItemGroup(
              members: [
                const PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.about,
                ),
                if (_updater case final updater?)
                  PlatformMenuItem(
                    label: l10n.checkForUpdatesMenuItem,
                    onSelected: updater.checkNow,
                  ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: '${l10n.settings}…',
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.comma,
                    meta: true,
                  ),
                  onSelected: () => router.go('/rooms/settings'),
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.servicesSubmenu,
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hide,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hideOtherApplications,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.showAllApplications,
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.quit,
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: 'File',
          menus: [
            PlatformMenuItem(
              label: l10n.newChat,
              shortcut: const SingleActivator(
                LogicalKeyboardKey.keyN,
                meta: true,
              ),
              onSelected: () => router.go('/rooms/newprivatechat'),
            ),
            PlatformMenuItem(
              label: l10n.newGroup,
              shortcut: const SingleActivator(
                LogicalKeyboardKey.keyN,
                meta: true,
                shift: true,
              ),
              onSelected: () => router.go('/rooms/newgroup'),
            ),
          ],
        ),
        PlatformMenu(
          label: 'Edit',
          menus: [
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: 'Undo',
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyZ,
                    meta: true,
                  ),
                  onSelected: () => _invoke(const UndoTextIntent(cause)),
                ),
                PlatformMenuItem(
                  label: 'Redo',
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyZ,
                    meta: true,
                    shift: true,
                  ),
                  onSelected: () => _invoke(const RedoTextIntent(cause)),
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: material.cutButtonLabel,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyX,
                    meta: true,
                  ),
                  onSelected: () =>
                      _invoke(const CopySelectionTextIntent.cut(cause)),
                ),
                PlatformMenuItem(
                  label: material.copyButtonLabel,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyC,
                    meta: true,
                  ),
                  onSelected: () => _invoke(CopySelectionTextIntent.copy),
                ),
                PlatformMenuItem(
                  label: material.pasteButtonLabel,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyV,
                    meta: true,
                  ),
                  onSelected: () => _invoke(const PasteTextIntent(cause)),
                ),
                PlatformMenuItem(
                  label: material.selectAllButtonLabel,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.keyA,
                    meta: true,
                  ),
                  onSelected: () => _invoke(const SelectAllTextIntent(cause)),
                ),
              ],
            ),
          ],
        ),
        PlatformMenu(
          label: 'View',
          menus: [
            PlatformMenuItem(
              label: l10n.chats,
              shortcut: const SingleActivator(
                LogicalKeyboardKey.digit1,
                meta: true,
              ),
              onSelected: () => router.go('/rooms'),
            ),
            // Mac apps' zoom commands, with the keys AppZoomScope also
            // answers. AppKit sees a menu item's key before the app does.
            PlatformMenuItemGroup(
              members: [
                PlatformMenuItem(
                  label: l10n.actualSizeMenuItem,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.digit0,
                    meta: true,
                  ),
                  onSelected: () =>
                      AppZoomController.instance.step(AppZoomStep.reset),
                ),
                PlatformMenuItem(
                  label: l10n.zoomInMenuItem,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.equal,
                    meta: true,
                  ),
                  onSelected: () =>
                      AppZoomController.instance.step(AppZoomStep.zoomIn),
                ),
                PlatformMenuItem(
                  label: l10n.zoomOutMenuItem,
                  shortcut: const SingleActivator(
                    LogicalKeyboardKey.minus,
                    meta: true,
                  ),
                  onSelected: () =>
                      AppZoomController.instance.step(AppZoomStep.zoomOut),
                ),
              ],
            ),
            const PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.toggleFullScreen,
                ),
              ],
            ),
          ],
        ),
        const PlatformMenu(
          label: 'Window',
          menus: [
            PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.minimizeWindow,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.zoomWindow,
                ),
              ],
            ),
            PlatformMenuItemGroup(
              members: [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.arrangeWindowsInFront,
                ),
              ],
            ),
          ],
        ),
      ],
      child: widget.child,
    );
  }
}
