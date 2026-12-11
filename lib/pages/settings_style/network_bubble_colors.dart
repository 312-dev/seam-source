// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings_style/network_icon_picker.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/merged_contacts/network_icons.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The style settings for bubble colours by network: a switch between one
/// colour per network and the theme's single colour, and a colour picker for
/// each bridged network the account has chats on. A network without a logo
/// also gets the icon picker on its tile (see [NetworkIcons]).
class NetworkBubbleColors extends StatefulWidget {
  final Client client;

  const NetworkBubbleColors({required this.client, super.key});

  @override
  State<NetworkBubbleColors> createState() => _NetworkBubbleColorsState();
}

class _NetworkBubbleColorsState extends State<NetworkBubbleColors> {
  static const _swatchSize = 32.0;

  /// Bridge ID to (name, space) for each bridged network the account has
  /// a chat on: first those with a direct chat whose other person is one
  /// of the bridge's ghosts, in room order, then those found only through
  /// their rooms' bridge state, such as a network with only groups or with
  /// direct chats missing from `m.direct`.
  Map<String, (String, Room?)> _networks(MatrixLocals locals) {
    final client = widget.client;
    final spaces = spacesByChild(client);
    final networks = <String, (String, Room?)>{};
    for (final room in client.rooms) {
      if (!room.isOneToOne) continue;
      final bridgeId = NetworkColors.bridgeIdOf(room);
      if (bridgeId == null || networks.containsKey(bridgeId)) continue;
      final space = spaces[room.id];
      networks[bridgeId] = (networkName(room, space, locals), space);
    }
    for (final room in client.rooms) {
      if (room.isSpace) continue;
      final bridgeId = NetworkColors.bridgeIdOfRoom(room);
      if (bridgeId == null || networks.containsKey(bridgeId)) continue;
      final space = spaces[room.id];
      // Without a space or a ghost to name it, the name the bridge state
      // gives the network ("Fastmail").
      final named = space == null && room.directChatMatrixID == null
          ? MatrixFeatures.forClient(client).bridgeOf(room)?.network
          : null;
      networks[bridgeId] = (named ?? networkName(room, space, locals), space);
    }
    return networks;
  }

  /// The network's logo, else its picked icon or initial on the colour its
  /// row has selected, with the letter or icon in the colour a bubble's
  /// text takes on it ([NetworkColors.foregroundOn]). A network without a
  /// logo has its tile as a button that picks the icon.
  Widget _networkTile(String bridgeId, String name, Room? space) {
    final color = NetworkColors.colorFor(bridgeId);
    final tile = Avatar(
      mxContent: space?.avatar,
      icon: NetworkIcons.forNetwork(space, bridgeId),
      name: name,
      size: 24,
      borderRadius: BorderRadius.circular(6),
      backgroundColor: color,
      textColor: color == null ? null : NetworkColors.foregroundOn(color),
    );
    if (space?.avatar != null) return tile;
    // A button the size of the tile, so the row lines up with those of
    // networks with a logo; its splash reaches past it.
    return Tooltip(
      message: L10n.of(context).networkIconChoose,
      child: Semantics(
        button: true,
        child: InkResponse(
          radius: 20,
          onTap: () async {
            final pick = await showNetworkIconPicker(
              context,
              network: name,
              selected: NetworkColors.iconPickedFor(bridgeId),
            );
            if (pick == null) return;
            await NetworkColors.pickIcon(
              bridgeId,
              pick.icon,
              client: widget.client,
            );
            if (mounted) setState(() {});
          },
          child: tile,
        ),
      ),
    );
  }

  Widget _swatch(String bridgeId, Color? color, {required bool selected}) {
    final theme = Theme.of(context);
    final shown = color ?? NetworkColors.defaults[bridgeId];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: Tooltip(
        message: color == null ? L10n.of(context).networkDefaultColor : '',
        child: InkWell(
          borderRadius: BorderRadius.circular(_swatchSize),
          onTap: () async {
            await NetworkColors.pick(bridgeId, color, client: widget.client);
            if (mounted) setState(() {});
          },
          child: Material(
            color: shown ?? theme.colorScheme.surfaceContainerHighest,
            shape: CircleBorder(
              side: color == null
                  ? BorderSide(color: theme.colorScheme.outline, width: 2)
                  : BorderSide.none,
            ),
            child: SizedBox.square(
              dimension: _swatchSize,
              child: selected
                  ? Icon(
                      Icons.check,
                      size: 16,
                      // As the bubble's own text reads on it.
                      color: shown == null
                          ? theme.colorScheme.onSurface
                          : NetworkColors.foregroundOn(shown),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final networks = _networks(MatrixLocals(l10n));
    if (networks.isEmpty) return const SizedBox.shrink();
    final perNetwork = AppSettings.networkBubbleColors.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(l10n.networkBubbleColorsTitle),
        SettingsGroup(
          children: [
            SettingsSwitchListTile.adaptive(
              title: l10n.chatListNetworkBadges,
              subtitle: l10n.chatListNetworkBadgesDescription,
              setting: AppSettings.chatListNetworkBadges,
            ),
            SettingsSwitchListTile.adaptive(
              title: l10n.networkBubbleColors,
              subtitle: l10n.networkBubbleColorsDescription,
              setting: AppSettings.networkBubbleColors,
              onChanged: (_) => setState(() {}),
            ),
            if (perNetwork)
              for (final MapEntry(key: bridgeId, value: (name, space))
                  in networks.entries)
                // A network's name over its row of swatches.
                SettingsGroupItem(
                  padding: const EdgeInsets.only(top: 12, bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: SettingsMetrics.rowInset,
                        ),
                        child: Row(
                          spacing: SettingsMetrics.iconGap,
                          children: [
                            _networkTile(bridgeId, name, space),
                            Expanded(
                              child: Text(
                                name,
                                style: theme.textTheme.bodyLarge,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: _swatchSize + 16,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: SettingsMetrics.rowInset - 6,
                          ),
                          children: [
                            _swatch(
                              bridgeId,
                              null,
                              selected:
                                  NetworkColors.pickedFor(bridgeId) == null,
                            ),
                            for (final color in Colors.primaries)
                              _swatch(
                                bridgeId,
                                Color(color.toARGB32()),
                                selected:
                                    NetworkColors.pickedFor(
                                      bridgeId,
                                    )?.toARGB32() ==
                                    color.toARGB32(),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ],
    );
  }
}
