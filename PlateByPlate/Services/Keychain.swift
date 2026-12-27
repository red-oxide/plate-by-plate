// SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Security

/// Access tokens, kept out of the app's files and its backups.
enum Keychain: String {
  case server
  case mealie

  private var query: [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: "org.red-oxide.plate-by-plate",
      kSecAttrAccount: rawValue,
    ]
  }

  var token: String? {
    var query = self.query
    query[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data
    else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  /// Replaces it; nil forgets it. False when the keychain wouldn't.
  @discardableResult
  func store(_ token: String?) -> Bool {
    SecItemDelete(query as CFDictionary)
    guard let token else { return true }
    var item = query
    item[kSecValueData] = Data(token.utf8)
    // Refreshing in the background needs it while the phone is locked.
    item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }
}
