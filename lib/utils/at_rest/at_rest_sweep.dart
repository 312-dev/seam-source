// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';

import 'package:fluffychat/utils/at_rest/at_rest_cipher.dart';
import 'package:fluffychat/utils/at_rest/at_rest_scratch.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import 'package:fluffychat/utils/notification_media.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Deletes [entity] (recursively for a folder), ignoring one already gone
/// or in use.
Future<void> deleteQuietly(FileSystemEntity entity) async {
  try {
    if (await entity.exists()) await entity.delete(recursive: true);
  } on FileSystemException catch (e) {
    Logs().d('Unable to delete ${entity.path}', e);
  }
}

/// A folder of short-lived copies (a file being shared, a calendar entry
/// being opened) under the temporary directory. Another app reads each copy
/// some time after it is handed over, so a copy stays until the next one is
/// made in the same folder or the app starts again ([AtRestSweep]).
class HandoverFolder {
  final String name;
  const HandoverFolder(this.name);

  static const share = HandoverFolder('seam_share');
  static const calendar = HandoverFolder('seam_calendar');

  static Directory? debugTemporaryDirectory;

  Future<Directory> directory() async => Directory(
    p.join(
      (debugTemporaryDirectory ?? await getTemporaryDirectory()).path,
      name,
    ),
  );

  /// Deletes every copy in the folder.
  Future<void> clear() async => deleteQuietly(await directory());

  /// A new, empty folder for one handover, the earlier ones deleted.
  Future<Directory> fresh() async {
    await clear();
    final dir = Directory(
      p.join(
        (await directory()).path,
        DateTime.now().microsecondsSinceEpoch.toString(),
      ),
    );
    return dir.create(recursive: true);
  }
}

/// Deletes the decrypted chat content earlier versions of the app left on
/// disk, and what this version leaves when it is stopped mid-way. Runs once
/// as the app's window starts. A file (not a folder) changed in the last
/// [settling] is left alone, as it may be one this run is writing.
abstract class AtRestSweep {
  static const settling = Duration(minutes: 1);

  /// Voice recordings, compression and transcription inputs, and voice
  /// messages written for playing, in the temporary directory.
  static final _looseFile = RegExp(
    r'^(voice_message_\d+\..+'
    r'|seam_compress(ed)?_.+'
    r'|transcribe_.+'
    r'|seam-event-\d+\.ics'
    r'|[A-Za-z0-9]{16,}_.+\.(ogg|oga|opus|m4a|mp3|aac|wav|caf|ogg\.caf))$',
  );

  /// A folder of the UUID share_plus makes for each file it shares.
  static final _uuidFolder = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static Future<void> atStart() async {
    if (PlatformInfos.isWeb) return;
    try {
      await sweep(
        temporary: await getTemporaryDirectory(),
        support: await getApplicationSupportDirectory(),
        fileCache: await getFileStorageLocation(),
        systemTemporary: Directory.systemTemp,
        notificationMedia: await _notificationMediaDirectory(),
        activeNotifications: await activeNotificationIds(),
        // %TEMP% on Windows is shared with every other app: only names this
        // app makes go from there.
        sharedTemporary: PlatformInfos.isWindows,
      );
    } catch (e, s) {
      Logs().w('Unable to sweep decrypted files', e, s);
    }
  }

  static Future<Directory?> _notificationMediaDirectory() async {
    if (PlatformInfos.isAndroid) return androidNotificationMediaDirectory();
    if (PlatformInfos.isWindows) return windowsNotificationMediaDirectory();
    if (PlatformInfos.isMacOS) return macosNotificationMediaDirectory();
    return null;
  }

  /// The sweep itself, on the given folders.
  static Future<void> sweep({
    required Directory temporary,
    required Directory support,
    required Directory? fileCache,
    required Directory systemTemporary,
    required Directory? notificationMedia,
    required Set<int>? activeNotifications,
    required bool sharedTemporary,
  }) async {
    String name(FileSystemEntity entity) => p.basename(entity.path);
    final settled = DateTime.now().subtract(settling);
    Future<List<FileSystemEntity>> list(Directory dir) async {
      if (!await dir.exists()) return const [];
      final entities = <FileSystemEntity>[];
      await for (final entity in dir.list()) {
        try {
          if (entity is! File ||
              (await entity.stat()).modified.isBefore(settled)) {
            entities.add(entity);
          }
        } on FileSystemException {
          // Gone while listed.
        }
      }
      return entities;
    }

    // The SDK's file cache: only sealed files, and the pictures named
    // notification_* that the iOS notification extension and the app keep
    // there of chat avatars, which are never end-to-end encrypted.
    if (fileCache != null) {
      for (final entity in await list(fileCache)) {
        if (entity is! File || name(entity).startsWith('notification_')) {
          continue;
        }
        if (!await AtRestCipher.isSealedFile(entity)) {
          await deleteQuietly(entity);
        }
      }
    }

    // Videos and their stills: only sealed ones.
    for (final folder in ['video_cache', 'video_posters']) {
      for (final entity in await list(
        Directory(p.join(temporary.path, folder)),
      )) {
        if (!name(entity).endsWith('.sealed')) await deleteQuietly(entity);
      }
    }

    // Voice message transcripts: only sealed ones.
    for (final entity in await list(
      Directory(p.join(support.path, 'transcripts')),
    )) {
      if (!name(entity).endsWith('.sealed')) await deleteQuietly(entity);
    }

    // Scratch copies and handovers of the last run.
    await deleteQuietly(
      Directory(p.join(temporary.path, AtRestScratch.folderName)),
    );
    for (final folder in [HandoverFolder.share, HandoverFolder.calendar]) {
      await deleteQuietly(Directory(p.join(temporary.path, folder.name)));
    }

    for (final entity in await list(temporary)) {
      final entityName = name(entity);
      if (entity is File && _looseFile.hasMatch(entityName)) {
        await deleteQuietly(entity);
      } else if (entity is Directory &&
          !sharedTemporary &&
          _uuidFolder.hasMatch(entityName)) {
        await deleteQuietly(entity);
      }
    }

    // Files pasted into the composer, copied to be sent.
    for (final entity in await list(systemTemporary)) {
      if (entity is Directory &&
          RegExp(r'^pasted[A-Za-z0-9_-]{4,}$').hasMatch(name(entity))) {
        await deleteQuietly(entity);
      }
    }

    if (notificationMedia != null) {
      await pruneNotificationMedia(
        notificationMedia,
        active: activeNotifications,
      );
    }
  }
}
