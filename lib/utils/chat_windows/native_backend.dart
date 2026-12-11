// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';

import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/chat_windows/macos_backend.dart';
import 'package:fluffychat/utils/chat_windows/win32_backend.dart';

/// The backend for this platform: Win32 windows on Windows, AppKit windows
/// on macOS where the runner allows them, none elsewhere.
Future<ChatWindowBackend?> createChatWindowBackend() async {
  if (Platform.isWindows) return Win32ChatWindowBackend();
  if (Platform.isMacOS) return MacosChatWindowBackend.prepare();
  return null;
}
