// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import FlutterMacOS
import LocalAuthentication

/// What lib/utils/device_lock.dart cannot read through local_auth: whether
/// Touch ID is set up but out of reach because the MacBook's lid is closed
/// (clamshell mode with an external display and keyboard), so the lock
/// screen can say why it asks for the login password.
///
/// `touchIdLidClosed` answers a bool: LAEnvironment's
/// `builtInSensorInaccessible` on macOS 15 and later, false before.
enum DeviceLockChannel {
  static let name = "chat.fluffy.fluffychat/device_lock"
  private static var channel: FlutterMethodChannel?

  static func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "touchIdLidClosed":
        result(touchIdLidClosed())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  static func touchIdLidClosed() -> Bool {
    if #available(macOS 15.0, *) {
      guard let biometry = LAEnvironment.currentUser.state.biometry else { return false }
      return biometry.isEnrolled && biometry.builtInSensorInaccessible
    }
    return false
  }
}
