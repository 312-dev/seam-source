import CryptoKit
import FlutterMacOS
import LocalAuthentication
import Security

/// The Secure Enclave side of lib/utils/at_rest/hardware_key/: P-256 keys
/// (KEKs) made in the Secure Enclave and kept in the data protection
/// keychain under the app's own access group, this device only, that wrap
/// and unwrap the at-rest DEK with ECIES
/// (`eciesEncryptionCofactorX963SHA256AESGCM`).
///
/// Methods (see `MethodChannelHardwareKey`):
/// - `capability` -> `{kind: "secureEnclave" | nil, presenceInHardware: true}`
/// - `createKey {tag, presence}`: with `presence`, the key's access control
///   adds `.userPresence`, so every unwrap asks for Touch ID, an Apple
///   Watch or the login password.
/// - `hasKey {tag}`, `deleteKey {tag}`
/// - `wrap {tag, data}`: with the public key, no prompt.
/// - `unwrap {tag, data, reason}`: errors `cancelled` (the prompt was
///   closed), `keyMissing` (no key under the tag: the Mac was erased or
///   restored, or the data came from another Mac), or `failed` with the
///   OSStatus for anything else. It never answers `badData`: a decrypt
///   error is not told apart from a passing one, and only a definite loss
///   may make the app wipe its data.
///
/// The unwrap blocks while the prompt is up, so it runs off the main
/// thread.
enum HardwareKeyChannel {
  static let name = "chat.fluffy.fluffychat/hardware_key"
  private static var channel: FlutterMethodChannel?
  private static let queue = DispatchQueue(label: "dev.seam.hardware-key")
  static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorX963SHA256AESGCM

  static func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let tag = args["tag"] as? String ?? ""
      switch call.method {
      case "capability":
        result([
          "kind": SecureEnclave.isAvailable ? "secureEnclave" : nil,
          "presenceInHardware": true,
        ] as [String: Any?])
      case "createKey":
        queue.async {
          let reply = createKey(tag: tag, presence: args["presence"] as? Bool ?? true)
          DispatchQueue.main.async { result(reply) }
        }
      case "hasKey":
        queue.async {
          let found: Bool
          if case .success = privateKey(tag: tag, context: nil) { found = true } else { found = false }
          DispatchQueue.main.async { result(found) }
        }
      case "deleteKey":
        queue.async {
          let status = SecItemDelete(baseQuery(tag: tag) as CFDictionary)
          let reply: Any? =
            status == errSecSuccess || status == errSecItemNotFound
            ? nil : FlutterError(code: "failed", message: "delete: \(status)", details: nil)
          DispatchQueue.main.async { result(reply) }
        }
      case "wrap":
        guard let data = (args["data"] as? FlutterStandardTypedData)?.data else {
          result(FlutterError(code: "failed", message: "no data", details: nil))
          return
        }
        queue.async {
          let reply = wrap(tag: tag, data: data)
          DispatchQueue.main.async { result(reply) }
        }
      case "unwrap":
        guard let data = (args["data"] as? FlutterStandardTypedData)?.data else {
          result(FlutterError(code: "failed", message: "no data", details: nil))
          return
        }
        let reason = args["reason"] as? String ?? ""
        queue.async {
          let reply = unwrap(tag: tag, data: data, reason: reason)
          DispatchQueue.main.async { result(reply) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  static func baseQuery(tag: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassKey,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrApplicationTag as String: Data(tag.utf8),
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
      kSecUseDataProtectionKeychain as String: true,
    ]
  }

  static func createKey(tag: String, presence: Bool) -> Any? {
    var flags: SecAccessControlCreateFlags = [.privateKeyUsage]
    if presence { flags.insert(.userPresence) }
    var error: Unmanaged<CFError>?
    guard
      let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error)
    else {
      return flutterError(error, "access control")
    }
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
      kSecUseDataProtectionKeychain as String: true,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: Data(tag.utf8),
        kSecAttrAccessControl as String: access,
      ] as [String: Any],
    ]
    guard SecKeyCreateRandomKey(attributes as CFDictionary, &error) != nil else {
      return flutterError(error, "create")
    }
    return nil
  }

  enum Lookup {
    case success(SecKey)
    case failure(OSStatus)
  }

  /// The private key's reference. Reading the reference never prompts; the
  /// access control applies when the key is used, with [context].
  static func privateKey(tag: String, context: LAContext?) -> Lookup {
    var query = baseQuery(tag: tag)
    query[kSecReturnRef as String] = true
    if let context { query[kSecUseAuthenticationContext as String] = context }
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status == errSecSuccess, let item else { return .failure(status) }
    return .success(item as! SecKey)
  }

  static func wrap(tag: String, data: Data) -> Any? {
    guard case .success(let key) = privateKey(tag: tag, context: nil) else {
      return FlutterError(code: "keyMissing", message: "no key \(tag)", details: nil)
    }
    guard let publicKey = SecKeyCopyPublicKey(key) else {
      return FlutterError(code: "failed", message: "no public key", details: nil)
    }
    var error: Unmanaged<CFError>?
    guard
      let wrapped = SecKeyCreateEncryptedData(publicKey, algorithm, data as CFData, &error)
    else {
      return flutterError(error, "wrap")
    }
    return FlutterStandardTypedData(bytes: wrapped as Data)
  }

  static func unwrap(tag: String, data: Data, reason: String) -> Any? {
    let context = LAContext()
    if !reason.isEmpty { context.localizedReason = reason }
    let key: SecKey
    switch privateKey(tag: tag, context: context) {
    case .success(let found):
      key = found
    case .failure(errSecItemNotFound):
      return FlutterError(code: "keyMissing", message: "no key \(tag)", details: nil)
    case .failure(let status):
      return FlutterError(code: "failed", message: "lookup: \(status)", details: nil)
    }
    var error: Unmanaged<CFError>?
    guard let plain = SecKeyCreateDecryptedData(key, algorithm, data as CFData, &error) else {
      let cfError = error?.takeRetainedValue()
      let code = cfError.map { CFErrorGetCode($0) } ?? 0
      let domain = cfError.map { CFErrorGetDomain($0) as String } ?? ""
      if isCancel(code: code, domain: domain) {
        return FlutterError(code: "cancelled", message: nil, details: nil)
      }
      return FlutterError(
        code: "failed", message: "unwrap: \(domain) \(code)", details: nil)
    }
    return FlutterStandardTypedData(bytes: plain as Data)
  }

  /// A prompt closed by the person or the system.
  static func isCancel(code: Int, domain: String) -> Bool {
    if code == Int(errSecUserCanceled) { return true }
    guard domain == LAErrorDomain else { return false }
    return [
      LAError.userCancel.rawValue, LAError.systemCancel.rawValue,
      LAError.appCancel.rawValue,
    ].contains(code)
  }

  static func flutterError(_ error: Unmanaged<CFError>?, _ step: String) -> FlutterError {
    let cfError = error?.takeRetainedValue()
    let code = cfError.map { CFErrorGetCode($0) } ?? 0
    let domain = cfError.map { CFErrorGetDomain($0) as String } ?? ""
    return FlutterError(code: "failed", message: "\(step): \(domain) \(code)", details: nil)
  }
}
