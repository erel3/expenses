import Foundation
import Security

/// One string in this device's Keychain: never synced through iCloud Keychain, never in a backup
/// restored elsewhere (`…ThisDeviceOnly`), readable once the device was unlocked after a restart
/// (Log Payment runs on a locked iPhone). On the Mac the data protection Keychain, the iPhone's
/// kind, shared by the direct and the App Store build (same application identifier).
struct KeychainSlot: Sendable {
  enum Value: Equatable {
    case found(String)
    case none
    /// Locked since restart, or no Keychain for this process (an unsigned test runner).
    case unavailable
  }

  let read: @Sendable () -> Value
  let write: @Sendable (String) -> Void

  static let device = KeychainSlot(account: "installID")

  init(read: @escaping @Sendable () -> Value, write: @escaping @Sendable (String) -> Void) {
    self.read = read
    self.write = write
  }

  init(account: String) {
    read = {
      var match = Self.query(account)
      match[kSecReturnData as String] = true
      var result: CFTypeRef?
      switch SecItemCopyMatching(match as CFDictionary, &result) {
      case errSecSuccess:
        guard let data = result as? Data, let text = String(bytes: data, encoding: .utf8) else { return .unavailable }
        return .found(text)
      case errSecItemNotFound: return .none
      default: return .unavailable
      }
    }
    write = { text in
      var item = Self.query(account)
      item[kSecValueData as String] = Data(text.utf8)
      item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      SecItemAdd(item as CFDictionary, nil)
    }
  }

  private static func query(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.akim.expenses",
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: false,
      kSecUseDataProtectionKeychain as String: true
    ]
  }
}
