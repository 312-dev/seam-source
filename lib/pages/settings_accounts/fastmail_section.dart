// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/fastmail_settings.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The Fastmail section of Settings > Accounts for [client]'s account: its
/// Matrix ID under the header, and whether the email bridge quotes the
/// email a reply answers ([FastmailSettings]).
///
/// It shows only once the bridge has answered. Any failure to read the
/// setting hides it: 404 when the account has no Fastmail login or the
/// bridge is older than the setting, and also any other error or no
/// connection, since a switch that cannot say where it stands would only
/// mislead.
class FastmailSection extends StatefulWidget {
  final Client client;

  const FastmailSection({required this.client, super.key});

  @override
  State<FastmailSection> createState() => _FastmailSectionState();
}

class _FastmailSectionState extends State<FastmailSection> {
  /// What the switch shows; null until the bridge has answered, and for
  /// good when it could not.
  bool? _quoteReplies;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settings = FastmailSettings.forClient(widget.client);
    if (settings == null) return;
    try {
      final value = await settings.quoteReplies();
      if (mounted) setState(() => _quoteReplies = value);
    } catch (e) {
      Logs().i('Fastmail settings of ${widget.client.userID} not shown', e);
    }
  }

  /// Shows [value] at once and stores it; a failure puts the switch back
  /// and says so.
  Future<void> _set(bool value) async {
    final before = _quoteReplies;
    setState(() => _quoteReplies = value);
    final messenger = ScaffoldMessenger.of(context);
    final failed = L10n.of(context).quoteEmailRepliesFailed;
    try {
      final settings = FastmailSettings.forClient(widget.client);
      if (settings == null) throw StateError('Not logged in');
      final stored = await settings.setQuoteReplies(value);
      if (mounted) setState(() => _quoteReplies = stored);
    } catch (e) {
      Logs().w('Could not change Fastmail quoted replies', e);
      if (!mounted) return;
      setState(() => _quoteReplies = before);
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final quoteReplies = _quoteReplies;
    if (quoteReplies == null) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(l10n.fastmail, description: widget.client.userID),
        SettingsGroup(
          children: [
            SettingsSwitchTile(
              leading: const Icon(Icons.format_quote_outlined),
              title: Text(l10n.quoteEmailReplies),
              subtitle: Text(l10n.quoteEmailRepliesDescription),
              value: quoteReplies,
              onChanged: _set,
            ),
          ],
        ),
      ],
    );
  }
}
