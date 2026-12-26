// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

class ErrorReporter {
  final BuildContext? context;
  final String? message;

  const ErrorReporter(this.context, [this.message]);

  static void onFlutterError(Object error, [StackTrace? stackTrace]) {
    if (AppSettings.autoSendErrorReports.value != true) {
      debugPrint('Exception caught but auto send crash reports is disabled.');
      debugPrint(error.toString());
      debugPrintStack(stackTrace: stackTrace);
      return;
    }
    final hash = (stackTrace ?? error).hashCode.toString();
    if (AppSettings.knownErrorHashes.value.contains(hash)) return;
    AppSettings.knownErrorHashes.setItem([
      ...AppSettings.knownErrorHashes.value,
      hash,
    ]);
    ErrorReporter(null, 'Flutter error').onErrorCallback(error, stackTrace);
  }

  Future<void> onErrorCallback(Object error, [StackTrace? stackTrace]) async {
    if (error is SocketException ||
        error is TlsException ||
        error is http.ClientException ||
        (error is MatrixException &&
            {
              MatrixError.M_UNKNOWN_TOKEN,
              MatrixError.M_LIMIT_EXCEEDED,
            }.contains(error.error))) {
      return;
    }
    Logs().e(message ?? 'Error caught', error, stackTrace);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _onErrorCallback(error, stackTrace),
    );
  }

  Future<void> _onErrorCallback(Object error, [StackTrace? stackTrace]) async {
    final context =
        this.context ??
        FluffyChatApp.router.routerDelegate.navigatorKey.currentContext;
    final text = '$error\n${stackTrace ?? ''}';

    if (context == null || !context.mounted) {
      debugPrint(
        'Exception caught but we have no mounted BuildContext to display a dialog to the user!\n$text',
      );
      return;
    }
    showAdaptiveDialog(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: Text(L10n.of(context).reportErrorDescription),
        content: SizedBox(
          height: 256,
          width: 256,
          child: SingleChildScrollView(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, fontFamily: 'RobotoMono'),
            ),
          ),
        ),
        actions: [
          AdaptiveDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(L10n.of(context).close),
          ),
          AdaptiveDialogAction(
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
            child: Text(L10n.of(context).copy),
          ),
          AdaptiveDialogAction(
            // Only the page: an address with the error in it would put user
            // IDs and server names in the web server's hands. Copy is there
            // for a person who wants to send the text.
            onPressed: () => launchUrl(
              AppConfig.newIssueUrl,
              mode: LaunchMode.externalApplication,
            ),
            child: Text(L10n.of(context).report),
          ),
        ],
      ),
    );
  }
}
