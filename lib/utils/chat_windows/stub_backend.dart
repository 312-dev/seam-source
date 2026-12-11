// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/chat_windows/chat_windows.dart';

/// Web build stand-in for `native_backend.dart`, whose backends need
/// `dart:ffi`: the web app has no windows of its own.
Future<ChatWindowBackend?> createChatWindowBackend() async => null;
