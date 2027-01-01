import Foundation
import Security

protocol ProviderKeyStore: Sendable {
    func read(for endpoint: URL) async throws -> String?
    func write(_ value: String?, for endpoint: URL) async throws
}

enum ProviderKeyError: Error {
    case unsupportedEndpoint, keychain, invalidKey
}

/// One generic password per exact server URL, including the port and path.
/// Keychain operations run off the main actor. Never copy a key into settings.
actor ProviderKeychain: ProviderKeyStore {
    static let shared = ProviderKeychain()

    private func query(_ url: URL) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.promptera.openai-compatible",
            kSecAttrAccount as String: url.absoluteString
        ]
    }

    func read(for endpoint: URL) throws -> String? {
        var request = query(endpoint)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else { throw ProviderKeyError.keychain }
        return value
    }

    func write(_ value: String?, for endpoint: URL) throws {
        var request = query(endpoint)
        guard let value else {
            let status = SecItemDelete(request as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ProviderKeyError.keychain }
            return
        }
        let attributes = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            request[kSecValueData as String] = Data(value.utf8)
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw ProviderKeyError.keychain }
        } else if status != errSecSuccess {
            throw ProviderKeyError.keychain
        }
    }
}
