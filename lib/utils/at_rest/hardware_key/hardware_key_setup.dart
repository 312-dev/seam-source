// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'dart:io';

import 'package:fluffychat/utils/at_rest/at_rest_key.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_channel.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/hardware_key_state.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/session_secrets.dart';
import 'package:fluffychat/utils/at_rest/hardware_key/sqlcipher_rekeyer.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/cipher.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Thrown where a database would open while the hardware key is set up but
/// its DEK is not unwrapped in this isolate. The database builder passes it
/// on instead of replacing the file.
class HardwareKeyLockedException implements Exception {
  const HardwareKeyLockedException();

  @override
  String toString() => 'The hardware key is set up but not unwrapped';
}

/// Puts [HardwareKey] together for the app, on the platforms that use one:
/// macOS (Secure Enclave) and Windows (TPM). Phones keep
/// [DatabasePasswordKeySource], whose secure storage the OS's data
/// protection covers, and so does Linux (`docs/platform-parity.md`).
abstract final class HardwareKeySetup {
  static bool get supported => PlatformInfos.isMacOS || PlatformInfos.isWindows;

  /// Where tests put the state file instead of the app support folder.
  @visibleForTesting
  static Directory? debugDirectory;

  static Future<File> stateFile() async {
    final directory = debugDirectory ?? await getApplicationSupportDirectory();
    return File(p.join(directory.path, 'hardware_key', 'state.json'));
  }

  /// Whether the hardware key is set up on this device: its state file
  /// exists. Cheap enough for every database open, from any isolate.
  static Future<bool> isSetUp() async {
    if (!supported) return false;
    return (await stateFile()).exists();
  }

  /// Every database file of the accounts in [store]: each SDK database and
  /// the message search index beside it.
  static Future<List<HardwareKeyDatabase>> databasesOf(
    SharedPreferences store,
  ) async {
    final names = store.getStringList(ClientManager.clientNamespace) ?? [];
    return [
      for (final name in names) ...[
        HardwareKeyDatabase(await databasePathFor(name)),
        HardwareKeyDatabase(
          p.setExtension(await databasePathFor(name), '.search.sqlite'),
          disposable: true,
        ),
      ],
    ];
  }

  /// The app's [HardwareKey], made [HardwareKey.instance] and, once
  /// [HardwareKey.active], the at-rest key's source ([AtRestKey.source]).
  static Future<HardwareKey> create(SharedPreferences store) async {
    final rekeyer = SqlCipherRekeyer(
      createDatabaseFactoryFfi(),
      () => databasesOf(store),
    );
    final secrets = platformSecretStorage();
    List<String> clientNames() =>
        store.getStringList(ClientManager.clientNamespace) ?? [];
    final key = HardwareKey(
      channel: const MethodChannelHardwareKey(),
      store: FileHardwareKeyStateStore(await stateFile()),
      rekeyer: rekeyer,
      passwords: const SecureStorageDatabasePassword(),
      // The databases and the SDK's copy of each session: sealed files
      // under the old key no longer open and are dropped as they are read.
      wipeLocalData: () async {
        for (final database in await rekeyer.databases()) {
          await rekeyer.delete(database);
        }
        await deleteSessionSecrets(secrets, clientNames());
      },
      sealSessionSecrets: (sessionKey) =>
          sealSessionSecrets(secrets, sessionKey, clientNames()),
    );
    return HardwareKey.instance = key;
  }

  /// Makes [key] the at-rest key's source once it holds the databases.
  static void useForMedia(HardwareKey key) {
    if (key.active) AtRestKey.source = key;
  }
}
