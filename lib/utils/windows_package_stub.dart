// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

import 'package:flutter/foundation.dart';

/// Web build stand-in for `windows_package_ffi.dart`, which needs
/// `dart:ffi`. The web app is never packaged.
abstract final class WindowsPackage {
  @visibleForTesting
  static bool? debugPackaged;

  @visibleForTesting
  static String? debugFamilyName;

  static bool get isPackaged => debugPackaged ?? false;

  static String? get familyName => debugFamilyName;
}

Future<String?> usePackageDataFolder({String? localAppData}) async => null;
