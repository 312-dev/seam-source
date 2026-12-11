// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/staged_media.dart';
import 'package:mime/mime.dart';

/// Wraps a pasted file path, typing it by its content when its name has no
/// known extension. Images copied from browsers and some apps reach the
/// clipboard as temp files named just "download", which would otherwise be
/// sent as an untyped attachment instead of an image.
///
/// Such a file is copied to a temp path with the matching extension, since
/// on native platforms an [XFile]'s name always comes from its path. Either
/// way the file is keyed by the pasted [path], so a draft stages it once.
Future<XFile> pastedFile(String path) async =>
    keyedByPath(await _typedFile(path), path);

Future<XFile> _typedFile(String path) async {
  if (lookupMimeType(path) != null) return XFile(path);
  final header = await File(path)
      .openRead(0, defaultMagicNumbersMaxLength)
      .fold<List<int>>([], (bytes, chunk) => bytes..addAll(chunk));
  final mimeType = lookupMimeType(path, headerBytes: header);
  if (mimeType == null) return XFile(path);

  final directory = await Directory.systemTemp.createTemp('pasted');
  final name =
      '${File(path).uri.pathSegments.last}.${extensionFromMime(mimeType)}';
  final typed = await File(
    path,
  ).copy('${directory.path}${Platform.pathSeparator}$name');
  return XFile(typed.path, mimeType: mimeType);
}

/// Wraps image bytes pasted from the clipboard (not a file) with the type
/// their content shows and a matching name, such as "image.png", so they are
/// sent as an image rather than an untyped, nameless file. The file is keyed
/// by those bytes, so a draft stages it once.
XFile pastedImageData(Uint8List bytes) {
  // Windows hands clipboard images over as BMP, which the mime package does
  // not recognise by its "BM" signature.
  final isBmp = bytes.length > 1 && bytes[0] == 0x42 && bytes[1] == 0x4D;
  final mimeType = isBmp
      ? 'image/bmp'
      : lookupMimeType('', headerBytes: bytes) ?? 'image/png';
  final name = 'image.${extensionFromMime(mimeType)}';
  // Native XFiles take their name from the path; the bytes stay in memory.
  return keyedByBytes(
    XFile.fromData(bytes, mimeType: mimeType, name: name, path: name),
    bytes,
  );
}
