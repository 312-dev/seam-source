// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

/// Lets what a chat shows put text into its composer, as the Copy button
/// of an email the bridge did not send does (see `EmailSend`). The chat
/// provides it over its timeline.
class ComposerInsert extends InheritedWidget {
  /// Replaces the composer's text with the text given and focuses it.
  final void Function(String text) insert;

  const ComposerInsert({required this.insert, required super.child, super.key});

  /// The chat's composer around [context], or null outside a chat.
  static void Function(String text)? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ComposerInsert>()?.insert;

  @override
  bool updateShouldNotify(ComposerInsert oldWidget) => false;
}
