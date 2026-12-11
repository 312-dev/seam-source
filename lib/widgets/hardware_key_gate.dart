// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_device_lock.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_setup.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/device_lock.dart';
import 'package:fluffychat/utils/locked_notifications.dart';
import 'package:fluffychat/widgets/lock_screen.dart';
import 'package:fluffychat/widgets/theme_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Opens the hardware key ([HardwareKey]) before any database opens, on the
/// platforms that use one ([HardwareKeySetup.supported]).
///
/// A KEK that asks for presence (the app lock is on) is unwrapped from the
/// lock screen, run as the app's only page until the device lock is passed:
/// that prompt is the app lock's too, so the app then opens unlocked. A KEK
/// that does not ask, a first start (which wraps a new DEK without any
/// prompt), and a device without a chip open without a page.
abstract final class HardwareKeyGate {
  /// Returns whether the device lock was passed here, for the app lock to
  /// start unlocked ([AppLockWidget.startUnlocked]).
  static Future<bool> open(
    SharedPreferences store, {
    required bool appLockOn,
    Color? dynamicPrimaryColor,
  }) async {
    final key = await HardwareKeySetup.create(store);
    final deviceLock = HardwareKeyDeviceLock(key, presence: appLockOn);
    var prompted = false;
    try {
      final needsPresence = await key.readState();
      Logs().i('Hardware key: ${key.capability}, presence: $needsPresence');
      HardwareKeyOpen? result;
      if (!needsPresence) {
        result = await key.open(presence: appLockOn, reason: '');
      }
      if (result == null ||
          result == HardwareKeyOpen.failed ||
          result == HardwareKeyOpen.cancelled) {
        final unlocked = Completer<void>();
        runApp(
          _GatePage(
            store: store,
            dynamicPrimaryColor: dynamicPrimaryColor,
            deviceLock: deviceLock,
            onUnlocked: unlocked.complete,
          ),
        );
        await unlocked.future;
        result = deviceLock.lastOpen;
        prompted = needsPresence;
      }
      if (result == HardwareKeyOpen.lostAndReset) await _sayLost();
    } catch (e, s) {
      Logs().e('Hardware key: unable to open', e, s);
    }
    HardwareKeySetup.useForMedia(key);
    if (key.active) DeviceLock.instance = deviceLock;
    applyShowContentWhileLocked(key, AppSettings.showContentWhileLocked.value);
    return prompted && key.active;
  }

  /// Applies the setting "show message content while locked": off, a
  /// notification posted while the app is locked says only "New message in
  /// Seam" until unlock; on, it shows the sender and message.
  static void applyShowContentWhileLocked(HardwareKey key, bool showContent) {
    LockedNotifications.policy = LockedNotifications.policyFor(
      active: key.active,
      showContent: showContent,
    );
  }

  static Future<void> _sayLost() async {
    final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
    await ClientManager.sendInitNotification(
      l10n.hardwareKeyLostTitle,
      l10n.hardwareKeyLostBody,
    );
  }
}

class _GatePage extends StatelessWidget {
  final SharedPreferences store;
  final Color? dynamicPrimaryColor;
  final DeviceLock deviceLock;
  final VoidCallback onUnlocked;

  const _GatePage({
    required this.store,
    required this.dynamicPrimaryColor,
    required this.deviceLock,
    required this.onUnlocked,
  });

  @override
  Widget build(BuildContext context) => ThemeBuilder(
    store: store,
    dynamicPrimaryColor: dynamicPrimaryColor,
    builder: (context, themeMode, primaryColor) => MaterialApp(
      title: AppSettings.applicationName.value,
      themeMode: themeMode,
      debugShowCheckedModeBanner: false,
      theme: FluffyThemes.buildTheme(context, Brightness.light, primaryColor),
      darkTheme: FluffyThemes.buildTheme(
        context,
        Brightness.dark,
        primaryColor,
      ),
      localizationsDelegates: [
        ...L10n.localizationsDelegates,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: L10n.supportedLocales,
      home: LockScreen(deviceLock: deviceLock, onUnlocked: onUnlocked),
    ),
  );
}
