// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_channel.dart';
import 'package:flutter/foundation.dart';

/// What is kept on disk for the hardware key: which KEK wraps the DEK, the
/// DEK wrapped, and whether the databases are still being moved to the
/// DEK's key. Nothing here opens anything without the chip.
@immutable
class HardwareKeyState {
  /// The KEK's tag in the chip.
  final String tag;
  final HardwareKeyKind kind;

  /// Whether the KEK asks for user presence on unwrap: on while the app
  /// lock is on.
  final bool presence;

  /// The DEK, wrapped by the KEK.
  final Uint8List wrapped;

  /// The rekey-in-progress marker: set before the first database is
  /// rekeyed and cleared once every one opens with the new key. While it is
  /// set, the old database password stays in secure storage.
  final bool rekeying;

  const HardwareKeyState({
    required this.tag,
    required this.kind,
    required this.presence,
    required this.wrapped,
    required this.rekeying,
  });

  HardwareKeyState copyWith({
    String? tag,
    bool? presence,
    Uint8List? wrapped,
    bool? rekeying,
  }) => HardwareKeyState(
    tag: tag ?? this.tag,
    kind: kind,
    presence: presence ?? this.presence,
    wrapped: wrapped ?? this.wrapped,
    rekeying: rekeying ?? this.rekeying,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'tag': tag,
    'kind': kind.name,
    'presence': presence,
    'wrapped': base64Encode(wrapped),
    'rekeying': rekeying,
  };

  static HardwareKeyState fromJson(Map<String, Object?> json) {
    if (json['version'] != 1) {
      throw FormatException('Unknown hardware key state ${json['version']}');
    }
    return HardwareKeyState(
      tag: json['tag'] as String,
      kind: HardwareKeyKind.values.byName(json['kind'] as String),
      presence: json['presence'] as bool,
      wrapped: base64Decode(json['wrapped'] as String),
      rekeying: json['rekeying'] as bool,
    );
  }
}

abstract interface class HardwareKeyStateStore {
  /// The state, or null when the hardware key has not been set up.
  Future<HardwareKeyState?> read();
  Future<void> write(HardwareKeyState state);
  Future<void> delete();
}

/// The state in one JSON file, replaced whole by a rename so a crash leaves
/// the old state or the new one.
class FileHardwareKeyStateStore implements HardwareKeyStateStore {
  final File file;

  FileHardwareKeyStateStore(this.file);

  /// Whether [file] exists, without parsing it. The database password
  /// lookup asks this on every open, from any isolate.
  bool get exists => file.existsSync();

  @override
  Future<HardwareKeyState?> read() async {
    if (!await file.exists()) return null;
    final json = jsonDecode(await file.readAsString());
    return HardwareKeyState.fromJson((json as Map).cast<String, Object?>());
  }

  @override
  Future<void> write(HardwareKeyState state) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<void> delete() async {
    if (await file.exists()) await file.delete();
  }
}
