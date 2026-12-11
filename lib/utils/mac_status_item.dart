// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/config/setting_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// The words of the menu bar extra, in the app's language.
class MacStatusItemLabels {
  /// What VoiceOver and the tooltip call the item.
  final String name;

  /// What VoiceOver calls it while chats are unread.
  final String unread;

  final String open;
  final String newChat;
  final String settings;
  final String quit;

  const MacStatusItemLabels({
    required this.name,
    required this.unread,
    required this.open,
    required this.newChat,
    required this.settings,
    required this.quit,
  });

  Map<String, String> toMap() => {
    'name': name,
    'unread': unread,
    'open': open,
    'newChat': newChat,
    'settings': settings,
    'quit': quit,
  };
}

/// Seam's menu bar extra on macOS, drawn by the runner
/// (macos/Runner/MenuBarChannel.swift): the glyph, with a dot while chats
/// are unread, and a menu with Open Seam, New chat, Settings and Quit Seam.
/// The runner opens the window and quits by itself and hands New chat and
/// Settings to the app as `action` calls.
///
/// It is shown while [AppSettings.showInMenuBar] is on, which it is unless
/// the user turns it off in Settings, Chat, Mac.
abstract final class MacStatusItem {
  static const channel = MethodChannel('dev.threeonetwo.seam/menu_bar');

  static MacStatusItemLabels? _labels;
  static bool _shown = false;
  static bool _unread = false;

  /// Shows the item if the setting is on, with [labels], and sends the menu
  /// items the runner hands back to [onAction] (`newChat`, `settings`).
  /// Called again when the app's language changes.
  static Future<void> start({
    required MacStatusItemLabels labels,
    required void Function(String action) onAction,
  }) async {
    _labels = labels;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'action' && call.arguments is String) {
        onAction(call.arguments as String);
      }
    });
    if (AppSettings.showInMenuBar.value) await _show();
  }

  /// Adds the item to the menu bar or takes it away, as the setting does.
  static Future<void> setShown(bool shown) async {
    if (!shown) {
      if (!_shown) return;
      _shown = false;
      await _invoke('hide');
      return;
    }
    if (_labels != null) await _show();
  }

  /// Whether any chat is unread: the item's glyph shows a dot while one is.
  static Future<void> setUnread(bool unread) async {
    if (unread == _unread) return;
    _unread = unread;
    if (_shown) await _invoke('setUnread', unread);
  }

  static Future<void> _show() async {
    _shown = true;
    await _invoke('show', {'labels': _labels!.toMap(), 'unread': _unread});
  }

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await channel.invokeMethod(method, arguments);
    } catch (e, s) {
      Logs().w('Unable to update the menu bar extra ($method)', e, s);
    }
  }

  @visibleForTesting
  static void debugReset() {
    _labels = null;
    _shown = false;
    _unread = false;
    channel.setMethodCallHandler(null);
  }
}
