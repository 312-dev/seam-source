// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// Whether Seam runs from its MSIX package, the Microsoft Store build, and
/// what changes when it does (see docs/windows-store.md).
library;

export 'windows_package_stub.dart'
    if (dart.library.ffi) 'windows_package_ffi.dart';
