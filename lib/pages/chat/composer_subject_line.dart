// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// The composer's email subject line, iMessage style: one line above the
/// message field, a divider between them. Shown only in a chat bridged to
/// email (docs/email-subject.md).
///
/// md.comp.filled-text-field.input-text: body-large (16 on 24) in
/// on-surface, its placeholder in on-surface-variant; the subject's own
/// text set in medium weight to read as a heading. md.comp.divider: 1 thick
/// in outline-variant, inset to the message text on the start side.
class ComposerSubjectLine extends StatelessWidget {
  final TextEditingController controller;

  /// Where the message text starts, so the subject and divider line up
  /// with it.
  final double textStart;

  const ComposerSubjectLine({
    required this.controller,
    required this.textStart,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(
      fontSize: 16,
      height: 1.5,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.only(
            start: textStart,
            end: 16,
            top: 6,
          ),
          child: TextField(
            key: const ValueKey('composer-subject'),
            controller: controller,
            maxLines: 1,
            textInputAction: TextInputAction.next,
            textCapitalization: TextCapitalization.sentences,
            style: style?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
            decoration: InputDecoration(
              hintText: L10n.of(context).emailSubject,
              hintStyle: style?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
            ),
          ),
        ),
        Divider(
          height: 1,
          thickness: 1,
          indent: textStart,
          endIndent: 16,
          color: theme.colorScheme.outlineVariant,
        ),
      ],
    );
  }
}
