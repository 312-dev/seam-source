// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

#ifndef RUNNER_HARDWARE_KEY_CHANNEL_H_
#define RUNNER_HARDWARE_KEY_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// The TPM side of lib/utils/at_rest/hardware_key/: RSA 2048 keys (KEKs) in
// the TPM through the Microsoft Platform Crypto Provider, one per tag, in
// the user's key store, that wrap and unwrap the at-rest DEK with RSA-OAEP
// and SHA-256. The TPM asks for no presence itself
// (`presenceInHardware: false`); the app asks Windows Hello before an
// unwrap while the app lock is on.
//
// Methods as on macOS (MethodChannelHardwareKey): capability, createKey,
// hasKey, deleteKey, wrap, unwrap. unwrap answers `keyMissing` when no key
// has the tag (the TPM was cleared, or the data came from another PC) and
// `failed` with the HRESULT for anything else; never `badData`, as only a
// definite loss may make the app wipe its data.
class HardwareKeyChannel {
 public:
  explicit HardwareKeyChannel(flutter::BinaryMessenger* messenger);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_HARDWARE_KEY_CHANNEL_H_
