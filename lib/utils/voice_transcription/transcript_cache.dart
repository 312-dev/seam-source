// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/at_rest/at_rest_key.dart';

/// Stores voice message transcripts as one file per event, so a transcript
/// survives restarts and a second request does not run whisper again. Each
/// file is sealed with the at-rest key ([AtRestKey]); without one a
/// transcript is kept in memory only.
class TranscriptCache {
  final Future<Directory> Function() _directory;
  final Map<String, String> _memory = {};

  TranscriptCache(this._directory);

  Future<String?> get(String eventId) async {
    final cached = _memory[eventId];
    if (cached != null) return cached;
    final file = await _file(eventId);
    if (!await file.exists()) return null;
    final cipher = await AtRestKey.cipher();
    final bytes = await cipher?.readFile(file);
    if (bytes == null) return null;
    return _memory[eventId] = utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> put(String eventId, String transcript) async {
    _memory[eventId] = transcript;
    final cipher = await AtRestKey.cipher();
    if (cipher == null) return;
    final file = await _file(eventId);
    await file.parent.create(recursive: true);
    await cipher.writeFile(file, utf8.encode(transcript));
  }

  // Event IDs can be up to 255 bytes and contain characters that are not
  // allowed in file names, so the file is named after their hash.
  Future<File> _file(String eventId) async {
    final directory = await _directory();
    final name = sha256.convert(utf8.encode(eventId)).toString();
    return File('${directory.path}${Platform.pathSeparator}$name.sealed');
  }
}
