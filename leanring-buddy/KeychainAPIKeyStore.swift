//
//  KeychainAPIKeyStore.swift
//  leanring-buddy
//
//  Stores the user's Anthropic and ElevenLabs API keys in the macOS Keychain,
//  encrypted by the system. Keys are typed into the notch panel and are never
//  written to UserDefaults, Info.plist, logs or the app bundle.
//

import Foundation
import Security

/// The raw value is the Keychain account name the key is stored under.
enum NudgeAPIKey: String, CaseIterable {
    case anthropic = "anthropic-api-key"
    case elevenLabs = "elevenlabs-api-key"
}

struct KeychainAPIKeyStoreError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        let systemMessage = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "Keychain error \(status): \(systemMessage)"
    }
}

enum KeychainAPIKeyStore {
    private static let serviceName = "\(Bundle.main.bundleIdentifier ?? "nudge").api-keys"

    static func read(_ apiKey: NudgeAPIKey) -> String? {
        var query = baseQuery(for: apiKey)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let keyData = item as? Data,
              let keyValue = String(data: keyData, encoding: .utf8),
              !keyValue.isEmpty else {
            return nil
        }

        return keyValue
    }

    static func save(_ keyValue: String, for apiKey: NudgeAPIKey) throws {
        let keyData = Data(keyValue.utf8)

        let updateStatus = SecItemUpdate(
            baseQuery(for: apiKey) as CFDictionary,
            [kSecValueData as String: keyData] as CFDictionary
        )

        if updateStatus == errSecItemNotFound {
            var newItem = baseQuery(for: apiKey)
            newItem[kSecValueData as String] = keyData
            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainAPIKeyStoreError(status: addStatus) }
            return
        }

        guard updateStatus == errSecSuccess else { throw KeychainAPIKeyStoreError(status: updateStatus) }
    }

    private static func baseQuery(for apiKey: NudgeAPIKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: apiKey.rawValue
        ]
    }
}
