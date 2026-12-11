// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';
import 'dart:math';

import 'package:fluffychat/utils/at_rest/at_rest_cipher.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Decrypted copies for the few tools that only read a file path and cannot
/// take an address from [MediaLoopbackServer]: the platform's frame grab for
/// a video poster, and the Ogg to CAF conversion of a voice message on iOS.
/// Each copy lives in `at_rest_scratch` under the temporary directory for as
/// long as its tool runs and is deleted right after; the folder is emptied
/// at every start of the app ([AtRestSweep]) for copies a crash left.
abstract class AtRestScratch {
  static const folderName = 'at_rest_scratch';

  @visibleForTesting
  static Directory? debugDirectory;

  static Future<Directory> directory() async {
    final dir =
        debugDirectory ??
        Directory(
          '${(await getTemporaryDirectory()).path}'
          '${Platform.pathSeparator}$folderName',
        );
    await dir.create(recursive: true);
    return dir;
  }

  static final _random = Random.secure();

  /// A path in the scratch folder no other copy uses, ending in
  /// [extension] (such as `.mp4`).
  static Future<String> newPath(String extension) async {
    final dir = await directory();
    final name = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '${dir.path}${Platform.pathSeparator}$name$extension';
  }

  /// Runs [body] with the path of a decrypted copy of the sealed [file],
  /// deleted when [body] is done.
  static Future<T> withOpenedCopy<T>(
    File file,
    AtRestCipher cipher,
    String extension,
    Future<T> Function(String path) body,
  ) async {
    final copy = File(await newPath(extension));
    try {
      final length = await AtRestCipher.contentLength(file);
      final sink = copy.openWrite();
      try {
        await sink.addStream(cipher.readRange(file, 0, length));
      } finally {
        await sink.close();
      }
      return await body(copy.path);
    } finally {
      await _delete(copy);
    }
  }

  /// Runs [body] with the path of a file holding [bytes], deleted when
  /// [body] is done, along with any file named in [alsoDelete].
  static Future<T> withBytes<T>(
    Uint8List bytes,
    String extension,
    Future<T> Function(String path) body, {
    List<String> Function(String path)? alsoDelete,
  }) async {
    final copy = File(await newPath(extension));
    try {
      await copy.writeAsBytes(bytes, flush: true);
      return await body(copy.path);
    } finally {
      await _delete(copy);
      for (final other in alsoDelete?.call(copy.path) ?? const <String>[]) {
        await _delete(File(other));
      }
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Emptied at the next start.
    }
  }
}
