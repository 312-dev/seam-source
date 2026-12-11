// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

#include "hardware_key_channel.h"

#include <windows.h>

#include <bcrypt.h>
#include <flutter/standard_method_codec.h>
#include <ncrypt.h>

#include <cstdint>
#include <string>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodResult;

constexpr char kChannel[] = "chat.fluffy.fluffychat/hardware_key";

std::wstring Widen(const std::string& utf8) {
  if (utf8.empty()) {
    return {};
  }
  int length = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                     static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), length);
  return wide;
}

std::string Hex(SECURITY_STATUS status) {
  char text[16];
  snprintf(text, sizeof(text), "0x%08lX", static_cast<unsigned long>(status));
  return text;
}

// Closes an NCrypt handle when it goes out of scope.
class Handle {
 public:
  Handle() = default;
  ~Handle() {
    if (value_ != 0) {
      ::NCryptFreeObject(value_);
    }
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  NCRYPT_HANDLE* out() { return &value_; }
  NCRYPT_PROV_HANDLE provider() const { return value_; }
  NCRYPT_KEY_HANDLE key() const { return value_; }
  // Hands the handle over, as NCryptDeleteKey frees it.
  NCRYPT_KEY_HANDLE release() {
    NCRYPT_HANDLE value = value_;
    value_ = 0;
    return value;
  }

 private:
  NCRYPT_HANDLE value_ = 0;
};

SECURITY_STATUS OpenProvider(Handle& provider) {
  return ::NCryptOpenStorageProvider(
      reinterpret_cast<NCRYPT_PROV_HANDLE*>(provider.out()),
      MS_PLATFORM_CRYPTO_PROVIDER, 0);
}

SECURITY_STATUS OpenKey(const Handle& provider, const std::wstring& tag,
                        Handle& key) {
  return ::NCryptOpenKey(provider.provider(),
                         reinterpret_cast<NCRYPT_KEY_HANDLE*>(key.out()),
                         tag.c_str(), 0, 0);
}

bool IsMissing(SECURITY_STATUS status) {
  return status == NTE_BAD_KEYSET || status == NTE_NO_KEY ||
         status == NTE_NOT_FOUND;
}

BCRYPT_OAEP_PADDING_INFO kOaep = {BCRYPT_SHA256_ALGORITHM, nullptr, 0};

// RSA-OAEP with the key's public half (|decrypt| false) or, in the TPM, its
// private half.
SECURITY_STATUS Crypt(const Handle& key, bool decrypt,
                      const std::vector<uint8_t>& in,
                      std::vector<uint8_t>& out) {
  auto call = decrypt ? ::NCryptDecrypt : ::NCryptEncrypt;
  DWORD size = 0;
  SECURITY_STATUS status =
      call(key.key(), const_cast<PBYTE>(in.data()),
           static_cast<DWORD>(in.size()), &kOaep, nullptr, 0, &size,
           NCRYPT_PAD_OAEP_FLAG);
  if (status != ERROR_SUCCESS) {
    return status;
  }
  out.resize(size);
  status = call(key.key(), const_cast<PBYTE>(in.data()),
                static_cast<DWORD>(in.size()), &kOaep, out.data(), size, &size,
                NCRYPT_PAD_OAEP_FLAG);
  out.resize(size);
  return status;
}

const std::vector<uint8_t>* Bytes(const EncodableMap& args, const char* name) {
  auto it = args.find(EncodableValue(name));
  if (it == args.end()) {
    return nullptr;
  }
  return std::get_if<std::vector<uint8_t>>(&it->second);
}

std::string Text(const EncodableMap& args, const char* name) {
  auto it = args.find(EncodableValue(name));
  if (it == args.end()) {
    return {};
  }
  const auto* text = std::get_if<std::string>(&it->second);
  return text == nullptr ? std::string() : *text;
}

void Handle_(const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<MethodResult<EncodableValue>> result) {
  const std::string& method = call.method_name();
  Handle provider;
  SECURITY_STATUS opened = OpenProvider(provider);
  if (method == "capability") {
    // The provider can open on a PC whose TPM is missing or off; it names
    // the TPM's platform only when there is one to use.
    bool tpm = false;
    if (opened == ERROR_SUCCESS) {
      wchar_t platform[256];
      DWORD size = 0;
      tpm = ::NCryptGetProperty(provider.provider(),
                                NCRYPT_PCP_PLATFORM_TYPE_PROPERTY,
                                reinterpret_cast<PBYTE>(platform),
                                sizeof(platform), &size, 0) == ERROR_SUCCESS;
    }
    EncodableMap reply;
    reply[EncodableValue("kind")] =
        tpm ? EncodableValue("tpm") : EncodableValue();
    reply[EncodableValue("presenceInHardware")] = EncodableValue(false);
    result->Success(EncodableValue(reply));
    return;
  }
  if (opened != ERROR_SUCCESS) {
    result->Error("failed", "no platform crypto provider: " + Hex(opened));
    return;
  }
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (args == nullptr) {
    result->Error("failed", method + " takes a map");
    return;
  }
  const std::wstring tag = Widen(Text(*args, "tag"));
  if (tag.empty()) {
    result->Error("failed", method + " takes a tag");
    return;
  }

  if (method == "createKey") {
    Handle key;
    SECURITY_STATUS status = ::NCryptCreatePersistedKey(
        provider.provider(), reinterpret_cast<NCRYPT_KEY_HANDLE*>(key.out()),
        BCRYPT_RSA_ALGORITHM, tag.c_str(), 0, NCRYPT_OVERWRITE_KEY_FLAG);
    if (status == ERROR_SUCCESS) {
      DWORD length = 2048;
      status = ::NCryptSetProperty(key.key(), NCRYPT_LENGTH_PROPERTY,
                                   reinterpret_cast<PBYTE>(&length),
                                   sizeof(length), 0);
    }
    if (status == ERROR_SUCCESS) {
      status = ::NCryptFinalizeKey(key.key(), 0);
    }
    if (status != ERROR_SUCCESS) {
      result->Error("failed", "create: " + Hex(status));
      return;
    }
    result->Success();
    return;
  }

  Handle key;
  SECURITY_STATUS status = OpenKey(provider, tag, key);
  if (method == "hasKey") {
    result->Success(EncodableValue(status == ERROR_SUCCESS));
    return;
  }
  if (method == "deleteKey") {
    if (IsMissing(status)) {
      result->Success();
      return;
    }
    if (status == ERROR_SUCCESS) {
      status = ::NCryptDeleteKey(key.release(), 0);
    }
    if (status != ERROR_SUCCESS) {
      result->Error("failed", "delete: " + Hex(status));
      return;
    }
    result->Success();
    return;
  }
  if (method != "wrap" && method != "unwrap") {
    result->NotImplemented();
    return;
  }
  if (IsMissing(status)) {
    result->Error("keyMissing", "no key");
    return;
  }
  if (status != ERROR_SUCCESS) {
    result->Error("failed", "open: " + Hex(status));
    return;
  }
  const auto* data = Bytes(*args, "data");
  if (data == nullptr) {
    result->Error("failed", method + " takes data");
    return;
  }
  std::vector<uint8_t> out;
  status = Crypt(key, method == "unwrap", *data, out);
  if (status != ERROR_SUCCESS) {
    result->Error("failed", method + ": " + Hex(status));
    return;
  }
  result->Success(EncodableValue(out));
  // This buffer's copy of the DEK; the codec's own copy is not reachable.
  ::SecureZeroMemory(out.data(), out.size());
}

}  // namespace

HardwareKeyChannel::HardwareKeyChannel(flutter::BinaryMessenger* messenger)
    : channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, kChannel, &flutter::StandardMethodCodec::GetInstance())) {
  // NCrypt calls are synchronous. Creating an RSA key in the TPM takes a
  // few seconds, once per KEK, before any page shows; an unwrap takes a
  // fraction of one.
  channel_->SetMethodCallHandler(Handle_);
}
