// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';

import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// [DatabaseRekeyer] over the bundled SQLCipher: `PRAGMA rekey` on each
/// file, opened on a connection of its own before the app opens any.
class SqlCipherRekeyer implements DatabaseRekeyer {
  final DatabaseFactory factory;
  final Future<List<HardwareKeyDatabase>> Function() _databases;

  SqlCipherRekeyer(this.factory, this._databases);

  @override
  Future<List<HardwareKeyDatabase>> databases() => _databases();

  /// The first 16 bytes of a plain SQLite file.
  static const _plainHeader = 'SQLite format 3\u0000';

  static Future<bool> _isPlain(File file) async {
    final raf = await file.open();
    try {
      final head = await raf.read(16);
      return String.fromCharCodes(head) == _plainHeader;
    } finally {
      await raf.close();
    }
  }

  Future<Database> _open(String path, String passphrase) =>
      factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          singleInstance: false,
          onConfigure: (db) async {
            await db.rawQuery("PRAGMA key = '${_quote(passphrase)}'");
            // SQLCipher reads the first page only on the first statement.
            await db.rawQuery('SELECT count(*) FROM sqlite_master');
          },
        ),
      );

  static String _quote(String value) => value.replaceAll("'", "''");

  Future<bool> _opens(String path, String passphrase) async {
    try {
      final db = await _open(path, passphrase);
      await db.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> opensWith(
    HardwareKeyDatabase database,
    String? passphrase,
  ) async {
    final file = File(database.path);
    if (!await file.exists() || await _isPlain(file)) return true;
    if (passphrase == null) return false;
    return _opens(database.path, passphrase);
  }

  @override
  Future<void> rekey(
    HardwareKeyDatabase database, {
    String? from,
    required String to,
  }) async {
    final file = File(database.path);
    if (!await file.exists() || await _isPlain(file)) return;
    if (await _opens(database.path, to)) return;
    if (from == null || !await _opens(database.path, from)) {
      throw StateError('${database.path} opens with neither key');
    }
    final db = await _open(database.path, from);
    try {
      await db.rawQuery("PRAGMA rekey = '${_quote(to)}'");
    } finally {
      await db.close();
    }
    if (!await _opens(database.path, to)) {
      throw StateError('${database.path} does not open after the rekey');
    }
    Logs().i('Hardware key: rekeyed ${database.path}');
  }

  @override
  Future<void> delete(HardwareKeyDatabase database) async {
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      final file = File('${database.path}$suffix');
      if (await file.exists()) await file.delete();
    }
  }
}
