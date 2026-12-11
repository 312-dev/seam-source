// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:flutter/foundation.dart';

/// Web build stand-in for `windows_clipboard_ffi.dart`, which needs
/// `dart:ffi`.
abstract final class WindowsClipboard {
  @visibleForTesting
  static int? debugSequenceNumber;
  @visibleForTesting
  static bool? debugHoldsEmojiPanelContent;

  static int get sequenceNumber => debugSequenceNumber ?? 0;

  static bool get holdsEmojiPanelContent =>
      debugHoldsEmojiPanelContent ?? false;
}
