// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/device_lock.dart';
import 'package:fluffychat/utils/locked_notifications.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/lock_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

/// The app lock: with it on, the app locks when it is hidden (sent to the
/// background, minimised) and [LockScreen] covers it until the device's
/// own lock is passed ([DeviceLock]). Seam keeps no PIN of its own.
class AppLockWidget extends StatefulWidget {
  const AppLockWidget({
    required this.child,
    required this.enabled,
    required this.isLoggedIn,
    this.turnedOffNotice = false,
    this.startUnlocked = false,
    this.navigatorKey,
    super.key,
  });

  /// Whether the app lock is on as the app starts ([AppLockStore.load]).
  final bool enabled;

  /// Whether the device lock was passed already as the app started, to
  /// unwrap the hardware key (`hardware_key_gate.dart`), so the app opens
  /// unlocked.
  final bool startUnlocked;

  /// Whether starting the app turned the app lock off, as it had a PIN and
  /// the device has no lock of its own to ask ([AppLockStore.load]). A
  /// dialog says so, over the page [navigatorKey] shows.
  final bool turnedOffNotice;
  final GlobalKey<NavigatorState>? navigatorKey;
  final bool isLoggedIn;
  final Widget child;

  @override
  State<AppLockWidget> createState() => AppLock();
}

class AppLock extends State<AppLockWidget> with WidgetsBindingObserver {
  bool _enabled = false;
  bool _isLocked = false;
  bool _paused = false;

  /// Whether the app lock is on and not paused for a system picker.
  bool get isActive => _enabled && !_paused;

  /// Whether the app lock is on.
  bool get enabled => _enabled;

  @override
  void initState() {
    _enabled = widget.enabled;
    _isLocked = isActive && !widget.startUnlocked;
    super.initState();
    LockedNotifications.isLocked = () => mounted && _isLocked;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback(_checkLoggedIn);
    if (widget.turnedOffNotice) {
      WidgetsBinding.instance.addPostFrameCallback(_showTurnedOffNotice);
    }
  }

  Future<void> _showTurnedOffNotice(_) async {
    final context = widget.navigatorKey?.currentContext;
    if (context == null) return;
    final l10n = L10n.of(context);
    await showOkAlertDialog(
      context: context,
      title: l10n.appLockTurnedOffTitle,
      message: l10n.appLockTurnedOffBody,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _checkLoggedIn(_) async {
    if (widget.isLoggedIn || !_enabled) return;
    await setEnabled(false);
    if (!mounted) return;
    setState(() => _isLocked = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (isActive && state == AppLifecycleState.hidden && !_isLocked) {
      showLockScreen();
    }
  }

  bool get isLocked => _isLocked;

  /// Turns the app lock on or off and stores it. Settings asks the device's
  /// lock first. A hardware key is wrapped again to ask for presence on
  /// unwrap while the app lock is on, and not while it is off.
  Future<void> setEnabled(bool enabled) async {
    await AppLockStore.setEnabled(enabled);
    _enabled = enabled;
    await HardwareKey.instance?.setPresence(enabled);
  }

  /// Takes the lock screen away, once the device's lock has been passed,
  /// and replaces the placeholder notifications posted while it showed
  /// ([LockedNotifications]).
  void unlock() {
    if (!mounted) return;
    setState(() => _isLocked = false);
    LockedNotifications.release();
  }

  /// Locks the app. Chat windows close, as the lock screen covers only the
  /// main window.
  void showLockScreen() {
    ChatWindows.instance.closeAll();
    setState(() {
      _isLocked = true;
    });
  }

  /// Keeps the app unlocked while [future] runs: a system picker hides the
  /// app on a phone.
  Future<T> pauseWhile<T>(Future<T> future) async {
    _paused = true;
    try {
      return await future;
    } finally {
      _paused = false;
    }
  }

  static AppLock of(BuildContext context) =>
      Provider.of<AppLock>(context, listen: false);

  @override
  Widget build(BuildContext context) => Provider<AppLock>(
    create: (_) => this,
    child: Stack(
      fit: StackFit.expand,
      children: [
        // Nothing under the lock screen takes the keyboard, such as a
        // chat's composer that had focus when the app locked.
        ExcludeFocus(excluding: _isLocked, child: widget.child),
        if (_isLocked) LockScreen(deviceLock: DeviceLock.instance),
      ],
    ),
  );
}
