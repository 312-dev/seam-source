// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:crypto/crypto.dart';

/// What makes two files staged in the composer the same media, so that a
/// draft holds each one once: a hash of the bytes for media that arrive as
/// bytes (a pasted picture, a keyboard's inserted GIF or sticker, a GIF
/// fetched from a clipboard link, a file pasted in a browser), and the
/// source path for files that arrive as paths (files pasted from a file
/// manager, files shared into the chat). Files from the pickers carry no
/// key and are always staged.
final _keys = Expando<String>('staged media key');

/// The key [file] was given, or null when it has none.
String? stagedMediaKey(XFile file) => _keys[file];

/// Keys [file] by a hash of [bytes], its content.
XFile keyedByBytes(XFile file, Uint8List bytes) {
  _keys[file] = 'bytes:${sha256.convert(bytes)}';
  return file;
}

/// Keys [file] by [path], the file it came from.
XFile keyedByPath(XFile file, String path) {
  _keys[file] = 'path:$path';
  return file;
}

/// The files in [incoming] that are not already in [staged], and not
/// repeated earlier in [incoming], by [stagedMediaKey]. Files with no key
/// all pass.
List<XFile> unstagedMedia(Iterable<XFile> staged, Iterable<XFile> incoming) {
  final seen = {for (final file in staged) ?stagedMediaKey(file)};
  return [
    for (final file in incoming)
      if (stagedMediaKey(file) == null || seen.add(stagedMediaKey(file)!)) file,
  ];
}
