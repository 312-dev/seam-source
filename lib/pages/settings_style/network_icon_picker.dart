// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/merged_contacts/network_icons.dart';
import 'package:material_ui/material_ui.dart';

/// What the icon picker returns: the [NetworkIcons.choices] name picked, or
/// null for the network's initial.
typedef NetworkIconPick = ({String? icon});

/// Opens a bottom sheet to pick an icon for the network called [network]
/// from [NetworkIcons.choices], with a search field over the icons' names
/// and a first tile that goes back to the network's initial. [selected] is
/// the current pick. Null when dismissed, by the close button or otherwise.
Future<NetworkIconPick?> showNetworkIconPicker(
  BuildContext context, {
  required String network,
  String? selected,
}) => showModalBottomSheet<NetworkIconPick>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => NetworkIconPicker(network: network, selected: selected),
);

/// The body of [showNetworkIconPicker].
class NetworkIconPicker extends StatefulWidget {
  final String network;
  final String? selected;

  const NetworkIconPicker({required this.network, this.selected, super.key});

  @override
  State<NetworkIconPicker> createState() => _NetworkIconPickerState();
}

class _NetworkIconPickerState extends State<NetworkIconPicker> {
  static const _tileSize = 56.0;
  String _query = '';

  Widget _tile({
    required Widget child,
    required String tooltip,
    required bool selected,
    required NetworkIconPick pick,
    Key? key,
  }) {
    final theme = Theme.of(context);
    return Tooltip(
      key: key,
      message: tooltip,
      child: Material(
        color: selected
            ? theme.colorScheme.secondaryContainer
            : Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).pop(pick),
          child: Semantics(
            button: true,
            selected: selected,
            label: tooltip,
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(
                  color: selected
                      ? theme.colorScheme.onSecondaryContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
                child: child,
              ),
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
    final query = _query.trim().toLowerCase().replaceAll('_', ' ');
    final matches = [
      for (final MapEntry(key: name, value: icon)
          in NetworkIcons.choices.entries)
        if (NetworkIcons.label(name).contains(query)) (name, icon),
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The sheet also closes by its drag handle, a tap on the scrim
          // or Back, each leaving the pick as it was.
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.networkIconTitle(widget.network),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                CloseButton(onPressed: () => Navigator.of(context).pop()),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SearchBar(
              key: const ValueKey('network_icon_search'),
              hintText: l10n.networkIconSearch,
              leading: const Icon(Icons.search),
              elevation: const WidgetStatePropertyAll(0),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: GridView.extent(
              maxCrossAxisExtent: _tileSize + 8,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                if (query.isEmpty)
                  _tile(
                    key: const ValueKey('network_icon_initial'),
                    tooltip: l10n.networkIconInitial,
                    selected: widget.selected == null,
                    pick: (icon: null),
                    child: Text(
                      widget.network.characters.firstOrNull ?? '@',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: widget.selected == null
                            ? theme.colorScheme.onSecondaryContainer
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                for (final (name, icon) in matches)
                  _tile(
                    key: ValueKey('network_icon_$name'),
                    tooltip: NetworkIcons.label(name),
                    selected: widget.selected == name,
                    pick: (icon: name),
                    child: Icon(icon),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
