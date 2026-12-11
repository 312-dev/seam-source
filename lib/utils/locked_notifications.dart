// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// What a notification shows while the app is locked.
enum LockedNotificationPolicy {
  /// The message, as while unlocked.
  showContent,

  /// "New message in Seam" and nothing else, replaced by the real
  /// notification, under the same identifier, once the app is unlocked.
  hideContent,
}

/// The mechanics for notifications that arrive while the app lock is
/// showing. [policy] is [LockedNotificationPolicy.hideContent] while a
/// hardware key holds the data (`HardwareKey.active`) and the setting
/// "show message content while locked"
/// (`AppSettings.showContentWhileLocked`) is off; null (content shows, as
/// before) elsewhere. `hardware_key_gate.dart` and Settings set it.
///
/// With [LockedNotificationPolicy.hideContent], the notification code posts
/// a placeholder and [hold]s what it would have shown. [release] hands those
/// back when the app unlocks, so each is posted again under the
/// placeholder's identifier and replaces it in place (macOS by identifier,
/// Windows by tag).
abstract final class LockedNotifications {
  static LockedNotificationPolicy? policy;

  /// The [policy] for a hardware key that is [active], with the setting
  /// [showContent].
  static LockedNotificationPolicy? policyFor({
    required bool active,
    required bool showContent,
  }) => active && !showContent ? LockedNotificationPolicy.hideContent : null;

  /// Whether the app lock is showing. Set by the app lock.
  static bool Function() isLocked = () => false;

  /// Posts again what was held, once the app unlocks. Set by the widget
  /// that posts notifications.
  static void Function(Object held)? onRelease;

  static final _held = <int, Object>{};

  /// Whether a notification posted now shows only the placeholder.
  static bool get hidesContent =>
      policy == LockedNotificationPolicy.hideContent && isLocked();

  /// Keeps [what] (the event) to post again under [id] after unlock. A
  /// later one under the same id replaces it, as its notification would.
  static void hold(int id, Object what) => _held[id] = what;

  /// Hands every held notification to [onRelease], oldest first.
  static void release() {
    final held = _held.values.toList();
    _held.clear();
    final post = onRelease;
    if (post == null) return;
    for (final what in held) {
      post(what);
    }
  }

  /// How many are held, for tests.
  static int get heldCount => _held.length;
}
