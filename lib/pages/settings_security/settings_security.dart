// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/device_lock.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/hardware_key_gate.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'settings_security_view.dart';

class SettingsSecurity extends StatefulWidget {
  const SettingsSecurity({super.key});

  @override
  SettingsSecurityController createState() => SettingsSecurityController();
}

class SettingsSecurityController extends State<SettingsSecurity>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Whether the device has a lock Seam can ask for, and which, read once
  /// per page and again on every resume: the person may have gone to the
  /// system's settings to set one up, or closed a Mac's lid.
  late Future<({bool supported, DeviceLockStatus status})> deviceLockFuture =
      _readDeviceLock();

  Future<({bool supported, DeviceLockStatus status})> _readDeviceLock() async {
    final deviceLock = DeviceLock.instance;
    return (
      supported: await deviceLock.isSupported(),
      status: await deviceLock.status(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    setState(() {
      deviceLockFuture = _readDeviceLock();
    });
  }

  /// Turns the app lock on or off once the device's lock has been passed.
  /// Turning it off asks too, unless the device no longer has a lock.
  Future<void> setAppLock(bool on) async {
    final appLock = AppLock.of(context);
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final supported = (await deviceLockFuture).supported;
    if (on || supported) {
      final macOS = PlatformInfos.isMacOS;
      final reason = on
          ? (macOS ? l10n.turnOnAppLockReasonMac : l10n.turnOnAppLockReason)
          : (macOS ? l10n.turnOffAppLockReasonMac : l10n.turnOffAppLockReason);
      // An Android PIN or pattern screen hides the app, which would lock it.
      final result = await appLock.pauseWhile(
        DeviceLock.instance.authenticate(reason),
      );
      if (result == DeviceLockResult.failed) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.unlockFailed)),
        );
      }
      if (result != DeviceLockResult.unlocked) return;
    }
    await appLock.setEnabled(on);
    if (!mounted) return;
    setState(() {});
  }

  /// What a notification posted while the app is locked shows, under a
  /// hardware key: the sender and message, or "New message" until unlock.
  Future<void> setShowContentWhileLocked(bool on) async {
    await AppSettings.showContentWhileLocked.setItem(on);
    final key = HardwareKey.instance;
    if (key != null) HardwareKeyGate.applyShowContentWhileLocked(key, on);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> deleteAccountAction() async {
    final l10n = L10n.of(context);
    final matrix = Matrix.of(context);
    if (await showOkCancelAlertDialog(
          useRootNavigator: false,
          context: context,
          title: l10n.warning,
          message: l10n.deactivateAccountWarning,
          okLabel: l10n.ok,
          cancelLabel: l10n.cancel,
          isDestructive: true,
        ) ==
        OkCancelResult.cancel) {
      return;
    }
    if (!mounted) return;
    final supposedMxid = matrix.client.userID!;
    final mxid = await showTextInputDialog(
      useRootNavigator: false,
      context: context,
      title: l10n.confirmMatrixId,
      validator: (text) =>
          text == supposedMxid ? null : l10n.supposedMxid(supposedMxid),
      isDestructive: true,
      okLabel: l10n.delete,
      cancelLabel: l10n.cancel,
    );
    if (mxid == null || mxid.isEmpty || mxid != supposedMxid) {
      return;
    }
    if (!mounted) return;
    final resp = await showFutureLoadingDialog(
      context: context,
      delay: false,
      future: () => matrix.client.uiaRequestBackground<IdServerUnbindResult?>(
        (auth) => matrix.client.deactivateAccount(auth: auth, erase: true),
      ),
    );

    if (!resp.isError) {
      if (!mounted) return;
      await showFutureLoadingDialog(
        context: context,
        future: () => matrix.client.logout(),
      );
    }
  }

  Future<void> dehydrateAction() => Matrix.of(context).dehydrateAction(context);

  Future<void> changeShareKeysWith(ShareKeysWith? shareKeysWith) async {
    if (shareKeysWith == null) return;
    AppSettings.shareKeysWith.setItem(shareKeysWith.name);
    Matrix.of(context).client.shareKeysWith = shareKeysWith;
    setState(() {});
  }

  /// What the homeserver allows changing, asked for once per page. Started
  /// from build, every rebuild (toggling a switch here) sent the request
  /// again.
  late final Future<Capabilities> capabilitiesFuture = Matrix.of(
    context,
  ).client.getCapabilities().timeout(const Duration(seconds: 10));

  @override
  Widget build(BuildContext context) => SettingsSecurityView(this);
}
