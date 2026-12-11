// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/at_rest/at_rest_sweep.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

extension MatrixFileExtension on MatrixFile {
  Future<void> save(BuildContext context) =>
      saveWith(ScaffoldMessenger.of(context));

  /// Saves the file and tells where it went in a snack bar of [scaffoldMessenger].
  /// The messenger belongs to the app, not to the screen that asked, so a
  /// save finishes after that screen is gone.
  Future<void> saveWith(ScaffoldMessengerState scaffoldMessenger) async {
    final l10n = L10n.of(scaffoldMessenger.context);
    final downloadPath = await FilePicker.saveFile(
      dialogTitle: l10n.saveFile,
      fileName: name,
      mimeType: mimeType,
      bytes: bytes,
    );
    if (downloadPath == null || !scaffoldMessenger.mounted) return;

    scaffoldMessenger.showSnackBar(
      SnackBar(
        content: Text(l10n.fileHasBeenSavedAt(downloadPath.toString())),
        showCloseIcon: true,
      ),
    );
  }

  FileType get filePickerFileType {
    if (this is MatrixImageFile) return FileType.image;
    if (this is MatrixAudioFile) return FileType.audio;
    if (this is MatrixVideoFile) return FileType.video;
    return FileType.any;
  }

  /// Shares the file through the system share sheet. The sheet takes a
  /// file, so a copy is written to the share folder ([HandoverFolder.share]):
  /// on iOS it is deleted when the sheet is done; elsewhere the app it went
  /// to may read it later, so it stays until the next share or the next
  /// start of the app.
  Future<void> share(BuildContext context) async {
    // Workaround for iPad from
    // https://github.com/fluttercommunity/plus_plugins/tree/main/packages/share_plus/share_plus#ipad
    final box = context.findRenderObject() as RenderBox?;

    final folder = await HandoverFolder.share.fresh();
    final copy = File(p.join(folder.path, _shareName(name)));
    await copy.writeAsBytes(bytes, flush: true);
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(copy.path, mimeType: mimeType)],
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } finally {
      if (PlatformInfos.isIOS) await HandoverFolder.share.clear();
    }
  }

  static String _shareName(String name) {
    final base = p.basename(name);
    return base.isEmpty || base == '.' || base == '..' ? 'file' : base;
  }

  MatrixFile get detectFileType {
    if (msgType == MessageTypes.Image) {
      return MatrixImageFile(bytes: bytes, name: name);
    }
    if (msgType == MessageTypes.Video) {
      return MatrixVideoFile(bytes: bytes, name: name);
    }
    if (msgType == MessageTypes.Audio) {
      return MatrixAudioFile(bytes: bytes, name: name);
    }
    return this;
  }

  String get sizeString => size.sizeString;
}
