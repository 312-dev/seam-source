// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// Which chip holds the key-encryption key (KEK) on this device.
enum HardwareKeyKind {
  /// A Mac's Secure Enclave (`macos/Runner/HardwareKeyChannel.swift`).
  secureEnclave,

  /// A Windows PC's TPM, through the Microsoft Platform Crypto Provider
  /// (`windows/runner/hardware_key_channel.cpp`).
  tpm,
}

/// What the device offers: a chip, or none (a VM, an older PC, a TPM turned
/// off, or a platform without the native side).
@immutable
class HardwareKeyCapability {
  /// Null when the device has no chip to hold the key.
  final HardwareKeyKind? kind;

  /// Whether the chip itself asks for user presence (Touch ID or the login
  /// password) when a key made with `presence` unwraps. Where it does not
  /// (Windows, where the TPM key has no UI policy), the app asks the
  /// device lock first and then unwraps without a prompt.
  final bool presenceInHardware;

  const HardwareKeyCapability(this.kind, {this.presenceInHardware = false});

  static const none = HardwareKeyCapability(null);

  bool get available => kind != null;

  @override
  String toString() =>
      'HardwareKeyCapability(${kind?.name ?? 'none'}, '
      'presenceInHardware: $presenceInHardware)';
}

/// How an unwrap ended.
enum UnwrapOutcome {
  unwrapped,

  /// The person closed the presence prompt, or the system did.
  cancelled,

  /// The KEK is gone: the TPM was cleared, the Mac was erased or restored,
  /// or the data came from another machine. The DEK cannot come back.
  keyMissing,

  /// The KEK is there but the wrapped bytes do not open with it: they were
  /// wrapped by another key or damaged. As final as [keyMissing].
  badData,

  /// Anything else (biometrics locked out, the chip busy). Worth trying
  /// again; never a reason to delete data.
  failed,
}

@immutable
class UnwrapResult {
  final UnwrapOutcome outcome;

  /// The DEK, only when [outcome] is [UnwrapOutcome.unwrapped].
  final Uint8List? key;

  const UnwrapResult(this.outcome, [this.key]);

  /// Whether the DEK can never be unwrapped again.
  bool get lost =>
      outcome == UnwrapOutcome.keyMissing || outcome == UnwrapOutcome.badData;
}

/// The native side that holds the KEK. Each KEK is named by a tag, so a new
/// one can be made before the old one is deleted.
abstract interface class HardwareKeyChannel {
  Future<HardwareKeyCapability> capability();

  /// Makes a KEK named [tag] in the chip. With [presence], every unwrap
  /// needs the user (Touch ID or the login password on a Mac).
  Future<void> createKey(String tag, {required bool presence});

  /// Whether a KEK named [tag] exists.
  Future<bool> hasKey(String tag);

  /// Encrypts [data] to the KEK named [tag]. Uses the public half only, so
  /// it never asks for presence.
  Future<Uint8List> wrap(String tag, Uint8List data);

  /// Decrypts [wrapped] with the KEK named [tag], showing [reason] in the
  /// presence prompt where the chip asks for one.
  Future<UnwrapResult> unwrap(String tag, Uint8List wrapped, String reason);

  /// Deletes the KEK named [tag]. Does nothing when there is none.
  Future<void> deleteKey(String tag);
}

/// [HardwareKeyChannel] over `chat.fluffy.fluffychat/hardware_key`.
///
/// Methods and replies:
/// - `capability` -> `{kind: 'secureEnclave' | 'tpm' | null,
///   presenceInHardware: bool}`
/// - `createKey {tag, presence}`, `deleteKey {tag}` -> null
/// - `hasKey {tag}` -> bool
/// - `wrap {tag, data}` -> bytes
/// - `unwrap {tag, data, reason}` -> bytes, or a PlatformException whose
///   code is `cancelled`, `keyMissing` or `badData` ([UnwrapOutcome]); any
///   other code is [UnwrapOutcome.failed].
class MethodChannelHardwareKey implements HardwareKeyChannel {
  final MethodChannel _channel;

  const MethodChannelHardwareKey([
    this._channel = const MethodChannel(channelName),
  ]);

  static const channelName = 'chat.fluffy.fluffychat/hardware_key';

  @override
  Future<HardwareKeyCapability> capability() async {
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>(
        'capability',
      );
      final kind = switch (reply?['kind']) {
        'secureEnclave' => HardwareKeyKind.secureEnclave,
        'tpm' => HardwareKeyKind.tpm,
        _ => null,
      };
      return HardwareKeyCapability(
        kind,
        presenceInHardware: reply?['presenceInHardware'] == true,
      );
    } on MissingPluginException {
      return HardwareKeyCapability.none;
    } catch (e, s) {
      Logs().w('Unable to ask whether the device has a key chip', e, s);
      return HardwareKeyCapability.none;
    }
  }

  @override
  Future<void> createKey(String tag, {required bool presence}) =>
      _channel.invokeMethod('createKey', {'tag': tag, 'presence': presence});

  @override
  Future<bool> hasKey(String tag) async =>
      await _channel.invokeMethod<bool>('hasKey', {'tag': tag}) ?? false;

  @override
  Future<Uint8List> wrap(String tag, Uint8List data) async {
    final wrapped = await _channel.invokeMethod<Uint8List>('wrap', {
      'tag': tag,
      'data': data,
    });
    if (wrapped == null) throw StateError('The key chip wrapped nothing');
    return wrapped;
  }

  @override
  Future<UnwrapResult> unwrap(
    String tag,
    Uint8List wrapped,
    String reason,
  ) async {
    try {
      final key = await _channel.invokeMethod<Uint8List>('unwrap', {
        'tag': tag,
        'data': wrapped,
        'reason': reason,
      });
      if (key == null) return const UnwrapResult(UnwrapOutcome.failed);
      return UnwrapResult(UnwrapOutcome.unwrapped, key);
    } on PlatformException catch (e) {
      final outcome = switch (e.code) {
        'cancelled' => UnwrapOutcome.cancelled,
        'keyMissing' => UnwrapOutcome.keyMissing,
        'badData' => UnwrapOutcome.badData,
        _ => UnwrapOutcome.failed,
      };
      if (outcome != UnwrapOutcome.cancelled) {
        Logs().w('Hardware key unwrap: ${e.code} ${e.message}');
      }
      return UnwrapResult(outcome);
    } on MissingPluginException {
      return const UnwrapResult(UnwrapOutcome.failed);
    }
  }

  @override
  Future<void> deleteKey(String tag) =>
      _channel.invokeMethod('deleteKey', {'tag': tag});
}
