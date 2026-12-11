// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

package chat.fluffy.fluffychat

import androidx.core.content.FileProvider

/**
 * Serves the pictures that message notifications show (see
 * `lib/utils/notification_media.dart`). A subclass of its own, so the
 * manifest merger does not clash with another plugin's plain `FileProvider`.
 */
class NotificationMediaProvider : FileProvider()
