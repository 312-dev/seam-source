// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/email_original_reader.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The "View original email" link at the start of the status line under an
/// email's text: an envelope and the words in the theme's primary colour,
/// with a slim stadium state layer, as the Replay link under a message sent
/// with an effect. Tapping it opens [original] in the [EmailOriginalReader].
class EmailOriginalLink extends StatelessWidget {
  /// The email's original HTML, a file event (see [EmailOriginals]).
  final Event original;

  /// The email's text, the message the link is under.
  final Event text;

  final List<Shadow>? shadows;

  const EmailOriginalLink({
    required this.original,
    required this.text,
    this.shadows,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    void open() =>
        EmailOriginalReader.open(context, original: original, text: text);
    return Semantics(
      button: true,
      label: L10n.of(context).viewOriginalEmail,
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        key: const ValueKey('email_original_link'),
        onTap: open,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.mail_outlined,
                size: 16,
                color: color,
                shadows: shadows,
              ),
              const SizedBox(width: 4),
              Text(
                L10n.of(context).viewOriginalEmail,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                  shadows: shadows,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
