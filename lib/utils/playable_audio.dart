// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/at_rest/at_rest_scratch.dart';
import 'package:fluffychat/utils/at_rest/media_loopback_server.dart';
import 'package:matrix/matrix.dart';
import 'package:ogg_caf_converter/ogg_caf_converter.dart';

/// Converts the Ogg file at the first path to a CAF file at the second.
typedef OggToCaf = Future<void> Function(String input, String output);

Future<void> _convertOggToCaf(String input, String output) =>
    OggCafConverter().convertOggToCaf(input: input, output: output);

/// An address a player plays the decrypted audio [file] from, served from
/// memory by [MediaLoopbackServer] so no decrypted copy stays on disk. With
/// [oggToCaf] (iOS, whose player has no Ogg Opus) an Ogg file is converted
/// first, through scratch copies deleted as soon as the conversion is read
/// back ([AtRestScratch]).
Future<Uri> playableAudio(MatrixFile file, {OggToCaf? oggToCaf}) async {
  var bytes = file.bytes;
  var mimeType = file.mimeType;
  var extension = _extensionOf(file.name);
  if (oggToCaf != null && mimeType.toLowerCase() == 'audio/ogg') {
    Logs().v('Convert ogg audio file for iOS...');
    bytes = await AtRestScratch.withBytes<Uint8List>(bytes, '.ogg', (
      path,
    ) async {
      await oggToCaf(path, '$path.caf');
      return File('$path.caf').readAsBytes();
    }, alsoDelete: (path) => ['$path.caf']);
    mimeType = 'audio/x-caf';
    extension = '.caf';
  }
  return MediaLoopbackServer.shared.serveBytes(
    bytes,
    name: 'audio$extension',
    mimeType: mimeType.isEmpty ? 'application/octet-stream' : mimeType,
  );
}

/// The converter [playableAudio] uses on iOS.
const OggToCaf iosOggToCaf = _convertOggToCaf;

String _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 && name.length - dot <= 6 ? name.substring(dot) : '';
}
