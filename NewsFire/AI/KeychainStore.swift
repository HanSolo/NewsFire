//
//  KeychainStore.swift
//  NewsFire
//
//  API keys for the cloud engines live in the Keychain, never in UserDefaults.
//

import Foundation
import Security

nonisolated enum KeychainStore {
    enum Account: String {
        case anthropic = "anthropic-api-key"
        case openAI    = "openai-api-key"
    }

    private static let service: String = "eu.hansolo.NewsFire.api-keys"

    private static func query(_ account: Account) -> [String: Any] {
        [kSecClass       as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account.rawValue]
    }

    static func read(_ account: Account) -> String? {
        var request: [String: Any] = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key  = String(data: data, encoding: .utf8) else { return nil }
        return key
    }

    @discardableResult
    static func write(_ key: String, account: Account) -> Bool {
        delete(account)
        var item: [String: Any] = query(account)
        item[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: Account) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
