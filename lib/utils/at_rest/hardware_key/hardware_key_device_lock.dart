// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/device_lock.dart';

/// The device lock while a hardware key wraps the at-rest key: at start, the
/// presence check that unlocks the app also unwraps the DEK, so the person
/// sees one prompt.
///
/// Where the chip asks for presence itself (the Secure Enclave), the
/// unwrap is the prompt. Where it does not (the TPM), the device lock asks
/// first and the unwrap follows without a prompt. Once the DEK is
/// unwrapped it stays for the life of the process, and this is the plain
/// device lock.
class HardwareKeyDeviceLock extends DeviceLock {
  final HardwareKey key;

  /// Whether a new KEK asks for presence when [authenticate] sets the
  /// hardware key up (the app lock's setting).
  final bool presence;

  /// How the last [authenticate] that opened the hardware key ended, for
  /// the start to tell a lost key from an unlock.
  HardwareKeyOpen? lastOpen;

  HardwareKeyDeviceLock(
    this.key, {
    this.presence = true,
    super.auth,
    super.channel,
  });

  @override
  Future<DeviceLockResult> authenticate(String reason) async {
    if (key.active) return super.authenticate(reason);
    if (!key.capability.presenceInHardware) {
      final asked = await super.authenticate(reason);
      if (asked != DeviceLockResult.unlocked) return asked;
    }
    final opened = lastOpen = await key.open(
      presence: presence,
      reason: reason,
    );
    return switch (opened) {
      HardwareKeyOpen.cancelled => DeviceLockResult.cancelled,
      HardwareKeyOpen.failed => DeviceLockResult.failed,
      _ => DeviceLockResult.unlocked,
    };
  }
}
