// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list_header.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:material_ui/material_ui.dart';

/// What the [UpdateCard] tells about.
enum UpdateCardKind {
  /// Seam was updated: the Seam glyph leads.
  updated,

  /// A newer version can be installed: the update icon leads.
  available,
}

/// A notice about an update, above the app: after one ("Seam was updated
/// to ...") or before one ("Update ... available"). A card on
/// primary-container, corner medium 12dp, so it stands out against the
/// surface, with [headline] and an optional [supporting] line in
/// on-primary-container, the main action as a filled button and Close as an
/// icon button. Wide, it is one row; on a phone the action sits below the
/// text.
///
/// Material 3 has no banner component, so [showUpdateCard] puts the card
/// in the [ScaffoldMessenger]'s banner slot, which [BelowBanner] lays the
/// page out below.
class UpdateCard extends StatelessWidget {
  final UpdateCardKind kind;
  final String headline;
  final String? supporting;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback onClose;

  const UpdateCard({
    required this.kind,
    required this.headline,
    this.supporting,
    required this.actionLabel,
    required this.onAction,
    required this.onClose,
    super.key,
  });

  /// From this width the card is one row.
  static const double rowWidth = 600;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final leading = switch (kind) {
      UpdateCardKind.updated => ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.asset(
          'assets/seam/seam_app_icon.png',
          width: 40,
          height: 40,
          excludeFromSemantics: true,
        ),
      ),
      UpdateCardKind.available => CircleAvatar(
        radius: 20,
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        child: const Icon(Icons.system_update_outlined, size: 24),
      ),
    };
    final supporting = this.supporting;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          headline,
          style: theme.textTheme.titleMedium?.copyWith(
            color: colors.onPrimaryContainer,
          ),
        ),
        if (supporting != null) ...[
          const SizedBox(height: 2),
          Text(
            supporting,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onPrimaryContainer,
            ),
          ),
        ],
      ],
    );
    final action = FilledButton(onPressed: onAction, child: Text(actionLabel));
    final close = IconButton(
      tooltip: L10n.of(context).close,
      onPressed: onClose,
      color: colors.onPrimaryContainer,
      icon: const Icon(Icons.close),
    );
    return Material(
      color: colors.primaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
        child: LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= rowWidth
              ? Row(
                  children: [
                    leading,
                    const SizedBox(width: 16),
                    Expanded(child: text),
                    const SizedBox(width: 16),
                    action,
                    const SizedBox(width: 8),
                    close,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: leading,
                        ),
                        const SizedBox(width: 16),
                        Expanded(child: text),
                        close,
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: action,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Shows [card] in [messenger]'s banner slot, in place of any banner
/// there. Where the app shows two columns it is inset from the window's
/// edges and from the panes below by the chat card's gutter
/// ([TwoColumnLayout.cardInset]), except on macOS, where it starts where the
/// chat list's search field below it does ([chatListMacInset]) and ends
/// where the pane below does; on a phone
/// 16 from the sides and 8 from the status bar and the page.
///
/// It enters on emphasized decelerate over md.sys.motion.duration.long2
/// (500 ms) and leaves on emphasized accelerate over short4 (200 ms), as
/// Material 3 gives an element entering the screen and one leaving it for
/// good.
void showUpdateCard(
  ScaffoldMessengerState messenger,
  UpdateCard card, {
  Key? key,
}) {
  final columns = FluffyThemes.isColumnMode(messenger.context);
  final side = columns ? TwoColumnLayout.cardInset : 16.0;
  final start = columns && PlatformInfos.isMacOS ? chatListMacInset : side;
  final gap = columns ? TwoColumnLayout.cardInset : 8.0;
  messenger
    ..clearMaterialBanners()
    ..showMaterialBanner(
      MaterialBanner(
        key: key,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        dividerColor: Colors.transparent,
        elevation: 0,
        padding: EdgeInsets.zero,
        margin: EdgeInsetsDirectional.fromSTEB(start, gap, side, gap),
        transitionDuration: Durations.long2,
        reverseTransitionDuration: Durations.short4,
        transitionCurve: Easing.emphasizedDecelerate,
        reverseTransitionCurve: Easing.emphasizedAccelerate,
        content: card,
        // The card holds its own actions; the banner asks for at least one.
        // Beside the content a lone action takes a 16 wide bar at the end,
        // which would push the card in from the window's edge, so the
        // empty one goes below it, with no height.
        actions: const [SizedBox.shrink()],
        forceActionsBelow: true,
        minActionBarHeight: 0,
      ),
    );
}
