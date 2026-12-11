// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// How the device unlocks Seam when the app lock is on: the device's own
/// lock, asked for through local_auth with biometrics or the device's
/// passcode, password, PIN or pattern allowed.
enum DeviceLockMethod {
  /// Touch ID, on a Mac or an iPhone.
  touchId,

  /// A Mac whose Touch ID cannot be used right now, or that has none: the
  /// login password, or an Apple Watch.
  macPassword,

  /// Face ID on an iPhone.
  faceId,

  /// An iPhone with no Face ID or Touch ID set up: its passcode.
  passcode,

  /// Windows Hello: face, fingerprint or the Windows Hello PIN.
  windowsHello,

  /// Android's BiometricPrompt, with the screen lock's PIN, pattern or
  /// password allowed.
  screenLock,
}

/// What the device offers for unlocking Seam at the moment it is asked.
/// Touch ID comes and goes on a Mac (lid closed with an external display),
/// so this is read again each time the lock screen shows and on every
/// resume.
@immutable
class DeviceLockStatus {
  final DeviceLockMethod method;

  /// Whether a face or fingerprint can be used right now. Only then does
  /// the lock screen ask the device without a click, as a password or PIN
  /// sheet that opens by itself is in the way.
  final bool biometricsUsable;

  /// macOS 15 and later: the Mac has Touch ID set up, but its built-in
  /// sensor is out of reach because the lid is closed
  /// (`LAEnvironmentMechanismBiometry.builtInSensorInaccessible`).
  final bool lidClosed;

  const DeviceLockStatus(
    this.method, {
    this.biometricsUsable = false,
    this.lidClosed = false,
  });

  /// Whether the lock screen asks the device as it shows or the app comes
  /// back: with a face or fingerprint usable, and not on Windows, where
  /// local_auth cannot tell Windows Hello's face or fingerprint from its
  /// PIN.
  bool get autoPrompt =>
      biometricsUsable && method != DeviceLockMethod.windowsHello;

  @override
  bool operator ==(Object other) =>
      other is DeviceLockStatus &&
      other.method == method &&
      other.biometricsUsable == biometricsUsable &&
      other.lidClosed == lidClosed;

  @override
  int get hashCode => Object.hash(method, biometricsUsable, lidClosed);

  @override
  String toString() =>
      'DeviceLockStatus(${method.name}, biometrics: $biometricsUsable, '
      'lidClosed: $lidClosed)';

  IconData get icon => switch (method) {
    DeviceLockMethod.touchId => Icons.fingerprint,
    DeviceLockMethod.macPassword => Icons.password,
    DeviceLockMethod.faceId => Icons.face_unlock_outlined,
    DeviceLockMethod.passcode => Icons.password,
    DeviceLockMethod.windowsHello => Icons.lock_open_outlined,
    DeviceLockMethod.screenLock => Icons.lock_open_outlined,
  };

  /// The lock screen's button.
  String button(L10n l10n) => switch (method) {
    DeviceLockMethod.touchId => l10n.unlockWithTouchId,
    DeviceLockMethod.macPassword => l10n.unlockWithPassword,
    DeviceLockMethod.faceId => l10n.unlockWithFaceId,
    DeviceLockMethod.passcode => l10n.unlockWithPasscode,
    DeviceLockMethod.windowsHello => l10n.unlockWithWindowsHello,
    DeviceLockMethod.screenLock => l10n.unlockWithScreenLock,
  };

  /// The lock screen's button while the device's prompt is open.
  String waiting(L10n l10n) => switch (method) {
    DeviceLockMethod.touchId => l10n.waitingForTouchId,
    DeviceLockMethod.macPassword => l10n.waitingForYourPassword,
    DeviceLockMethod.faceId => l10n.waitingForFaceId,
    DeviceLockMethod.passcode => l10n.waitingForYourPasscode,
    DeviceLockMethod.windowsHello => l10n.waitingForWindowsHello,
    DeviceLockMethod.screenLock => l10n.waitingForScreenLock,
  };

  /// The lock screen's line under "Seam is locked".
  String body(L10n l10n) => switch (method) {
    DeviceLockMethod.touchId =>
      PlatformInfos.isMacOS ? l10n.lockBodyMacTouchId : l10n.lockBodyIosTouchId,
    DeviceLockMethod.macPassword =>
      lidClosed ? l10n.lockBodyMacLidClosed : l10n.lockBodyMacPassword,
    DeviceLockMethod.faceId => l10n.lockBodyFaceId,
    DeviceLockMethod.passcode => l10n.lockBodyPasscode,
    DeviceLockMethod.windowsHello => l10n.lockBodyWindowsHello,
    DeviceLockMethod.screenLock => l10n.lockBodyScreenLock,
  };

  /// The switch in Settings > Security.
  String settingTitle(L10n l10n) => switch (method) {
    DeviceLockMethod.touchId => l10n.lockSeamWithTouchId,
    DeviceLockMethod.macPassword => l10n.lockSeamWithMacPassword,
    DeviceLockMethod.faceId => l10n.lockSeamWithFaceId,
    DeviceLockMethod.passcode => l10n.lockSeamWithPasscode,
    DeviceLockMethod.windowsHello => l10n.lockSeamWithWindowsHello,
    DeviceLockMethod.screenLock => l10n.lockSeamWithScreenLock,
  };

  /// The switch's subtitle in Settings > Security.
  String settingSubtitle(L10n l10n) => switch (method) {
    DeviceLockMethod.touchId =>
      PlatformInfos.isMacOS
          ? l10n.lockSettingMacTouchId
          : l10n.lockSettingIosTouchId,
    DeviceLockMethod.macPassword => l10n.lockSettingMacPassword,
    DeviceLockMethod.faceId => l10n.lockSettingFaceId,
    DeviceLockMethod.passcode => l10n.lockSettingPasscode,
    DeviceLockMethod.windowsHello => l10n.lockSettingWindowsHello,
    DeviceLockMethod.screenLock => l10n.lockSettingScreenLock,
  };

  /// What Settings > Security says on a device with no lock set up, where
  /// the switch is off and cannot be turned on.
  static String unavailable(L10n l10n) {
    if (PlatformInfos.isMacOS) return l10n.deviceLockUnavailableMac;
    if (PlatformInfos.isIOS) return l10n.deviceLockUnavailableIos;
    if (PlatformInfos.isWindows) return l10n.deviceLockUnavailableWindows;
    return l10n.deviceLockUnavailableAndroid;
  }
}

/// How a request to the device's lock ended.
enum DeviceLockResult {
  unlocked,

  /// The person closed the prompt, or the system did (the app went to the
  /// background). Windows reports a cancel as a plain failure, so this also
  /// covers a prompt Windows Hello gave up on.
  cancelled,

  /// The prompt could not be shown or failed for another reason, such as
  /// biometrics locked out or no device lock set up.
  failed,
}

/// The device's own lock, through local_auth, plus on macOS whether Touch
/// ID is out of reach because the lid is closed
/// (`macos/Runner/DeviceLockChannel.swift`).
class DeviceLock {
  final LocalAuthentication _auth;
  final MethodChannel _channel;

  DeviceLock({LocalAuthentication? auth, MethodChannel? channel})
    : _auth = auth ?? LocalAuthentication(),
      _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'chat.fluffy.fluffychat/device_lock';

  /// The one the app uses. Tests put a fake one here.
  static DeviceLock instance = DeviceLock();

  /// Whether the device has a lock set up that Seam can ask for: a
  /// passcode, password, PIN, pattern or Windows Hello.
  Future<bool> isSupported() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (e, s) {
      Logs().w('Unable to ask whether the device has a lock', e, s);
      return false;
    }
  }

  /// How the device would unlock Seam right now.
  Future<DeviceLockStatus> status() async {
    var biometrics = const <BiometricType>[];
    try {
      biometrics = await _auth.getAvailableBiometrics();
    } catch (e, s) {
      Logs().w('Unable to read the available biometrics', e, s);
    }
    final usable = biometrics.isNotEmpty;
    if (PlatformInfos.isMacOS) {
      if (usable) {
        return const DeviceLockStatus(
          DeviceLockMethod.touchId,
          biometricsUsable: true,
        );
      }
      return DeviceLockStatus(
        DeviceLockMethod.macPassword,
        lidClosed: await _touchIdLidClosed(),
      );
    }
    if (PlatformInfos.isIOS) {
      if (biometrics.contains(BiometricType.face)) {
        return const DeviceLockStatus(
          DeviceLockMethod.faceId,
          biometricsUsable: true,
        );
      }
      if (usable) {
        return const DeviceLockStatus(
          DeviceLockMethod.touchId,
          biometricsUsable: true,
        );
      }
      return const DeviceLockStatus(DeviceLockMethod.passcode);
    }
    if (PlatformInfos.isWindows) {
      return DeviceLockStatus(
        DeviceLockMethod.windowsHello,
        biometricsUsable: usable,
      );
    }
    return DeviceLockStatus(
      DeviceLockMethod.screenLock,
      biometricsUsable: usable,
    );
  }

  /// macOS 15 and later: whether Touch ID is set up but unreachable with
  /// the lid closed. False where the runner cannot tell.
  Future<bool> _touchIdLidClosed() async {
    try {
      return await _channel.invokeMethod<bool>('touchIdLidClosed') ?? false;
    } on MissingPluginException {
      return false;
    } catch (e, s) {
      Logs().w('Unable to ask whether Touch ID is out of reach', e, s);
      return false;
    }
  }

  /// Asks the device's lock, showing [reason] where the platform shows one.
  /// Biometrics or the device's passcode, password, PIN or pattern: Windows
  /// refuses `biometricOnly`, and a Mac with its lid closed has only the
  /// password.
  Future<DeviceLockResult> authenticate(String reason) async {
    try {
      final unlocked = await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
      return unlocked ? DeviceLockResult.unlocked : DeviceLockResult.cancelled;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.timeout:
          return DeviceLockResult.cancelled;
        default:
          Logs().w('The device lock failed: ${e.code.name} ${e.description}');
          return DeviceLockResult.failed;
      }
    } catch (e, s) {
      Logs().w('The device lock failed', e, s);
      return DeviceLockResult.failed;
    }
  }
}

/// Where the app lock's setting is kept, in the platform's secure storage.
abstract final class AppLockStore {
  /// 'true' while the app lock is on.
  static const deviceLockKey = 'dev.seam.device_lock';

  /// The PIN of the lock this one replaced, kept until [load] has moved it
  /// over.
  static const legacyPinKey = 'chat.fluffy.app_lock';
  static const legacyBiometricsKey = 'chat.fluffy.use_biometrics';

  static const _storage = FlutterSecureStorage();

  static Future<void> setEnabled(bool enabled) =>
      _storage.write(key: deviceLockKey, value: enabled.toString());

  /// Whether the app lock is on, moving a PIN lock over first: a PIN of 4
  /// or more digits turns the device lock on and is then deleted. Where the
  /// device has no lock to ask, the app lock goes off instead and
  /// [turnedOff] is true, once, so the app can say so.
  static Future<({bool enabled, bool turnedOff})> load(
    DeviceLock deviceLock,
  ) async {
    final stored = await _storage.read(key: deviceLockKey);
    if (stored != null) return (enabled: stored == 'true', turnedOff: false);

    final pin = await _storage.read(key: legacyPinKey);
    final hadPin = pin != null && pin.length >= 4 && int.tryParse(pin) != null;
    var enabled = false;
    var turnedOff = false;
    if (hadPin) {
      enabled = await deviceLock.isSupported();
      turnedOff = !enabled;
      Logs().i(
        'App lock: moved the PIN lock to the device lock, '
        '${enabled ? 'on' : 'off, as the device has no lock'}',
      );
    }
    // The new setting first, so the lock stays on if the app stops
    // between the two.
    await setEnabled(enabled);
    await _storage.delete(key: legacyPinKey);
    await _storage.delete(key: legacyBiometricsKey);
    return (enabled: enabled, turnedOff: turnedOff);
  }
}
