// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:material_ui/material_ui.dart';

class DialogTextField extends StatelessWidget {
  final TextEditingController? controller;
  final String? hintText;
  final String? labelText;
  final String? initialText;
  final String? counterText;
  final String? prefixText;
  final String? suffixText;
  final String? errorText;
  final bool obscureText;
  final bool isDestructive = false;
  final int? minLines;
  final int? maxLines;
  final TextInputType? keyboardType;
  final int? maxLength;
  final bool autocorrect = true;
  final bool readOnly;
  final TextStyle? textStyle;

  const DialogTextField({
    super.key,
    this.hintText,
    this.labelText,
    this.initialText,
    this.prefixText,
    this.suffixText,
    this.minLines,
    this.maxLines,
    this.keyboardType,
    this.maxLength,
    this.controller,
    this.counterText,
    this.errorText,
    this.obscureText = false,
    this.readOnly = false,
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The app's text field on every platform, the Cupertino dialogs on
    // Apple's included, so a hint and a prefix or suffix share a baseline.
    // A Cupertino dialog has no Material of its own for the field to sit on.
    return Material(
      type: MaterialType.transparency,
      child: TextField(
        readOnly: readOnly,
        controller: controller,
        obscureText: obscureText,
        minLines: minLines,
        maxLines: maxLines,
        maxLength: maxLength,
        keyboardType: keyboardType,
        autocorrect: autocorrect,
        style: textStyle,
        decoration: InputDecoration(
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
            borderSide: BorderSide(color: theme.dividerColor),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
            borderSide: BorderSide(color: theme.dividerColor),
          ),
          filled: true,
          fillColor: theme.colorScheme.surfaceBright,
          errorText: errorText,
          hintText: hintText,
          labelText: labelText,
          prefixText: prefixText,
          suffixText: suffixText,
          counterText: counterText,
          // A prefix or suffix shows while the field is empty and not
          // focused too: it is part of what the field asks for, such as the
          // "@domain" an address ends in.
          floatingLabelBehavior: prefixText != null || suffixText != null
              ? FloatingLabelBehavior.always
              : null,
        ),
      ),
    );
  }
}
