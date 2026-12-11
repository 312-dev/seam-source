// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:typed_data';

import 'package:fluffychat/utils/at_rest/at_rest_key.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The SDK database with its file cache sealed by the at-rest key
/// ([AtRestKey]). The SDK keeps the file and thumbnail of a message being
/// sent there as they are, before it encrypts them, and leaves them after a
/// failed send; it also keeps downloads and uploads. Every one of them goes
/// to disk sealed here.
///
/// Without a key nothing is kept: [storeFile] writes nothing and [getFile]
/// finds nothing, so a retry of a failed send has no file to send again.
/// A file that is not sealed (left by an older version) or does not open is
/// deleted and reported missing.
class SealedFileDatabase extends MatrixSdkDatabase {
  SealedFileDatabase.buildWithoutOpen(
    super.name, {
    super.database,
    super.sqfliteFactory,
    super.maxFileSize,
    super.secureStorage,
    super.fileStorageLocation,
    super.deleteFilesAfterDuration,
  }) : super.buildWithoutOpen();

  static Future<SealedFileDatabase> init(
    String name, {
    Database? database,
    DatabaseFactory? sqfliteFactory,
    int maxFileSize = 0,
    ({
      Future<String?> Function(String key) read,
      Future<void> Function(String key, String value) write,
      Future<void> Function(String key) delete,
    })?
    secureStorage,
    Uri? fileStorageLocation,
    Duration? deleteFilesAfterDuration,
  }) async {
    final db = SealedFileDatabase.buildWithoutOpen(
      name,
      database: database,
      sqfliteFactory: sqfliteFactory,
      maxFileSize: maxFileSize,
      secureStorage: secureStorage,
      fileStorageLocation: fileStorageLocation,
      deleteFilesAfterDuration: deleteFilesAfterDuration,
    );
    await db.open();
    return db;
  }

  @override
  Future<void> storeFile(Uri mxcUri, Uint8List bytes, int time) async {
    if (!supportsFileStoring) return;
    final cipher = await AtRestKey.cipher();
    if (cipher == null) return;
    await super.storeFile(mxcUri, await cipher.seal(bytes), time);
  }

  @override
  Future<Uint8List?> getFile(Uri mxcUri) async {
    final stored = await super.getFile(mxcUri);
    if (stored == null) return null;
    final cipher = await AtRestKey.cipher();
    final plain = await cipher?.open(stored);
    if (plain == null) {
      Logs().w('Dropping a cached file that is not sealed with this key');
      await deleteFile(mxcUri);
    }
    return plain;
  }
}
