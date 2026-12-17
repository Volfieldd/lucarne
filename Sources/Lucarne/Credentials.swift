import Foundation
import HomeyKit
import Security

/// Adresse de la Homey (UserDefaults) et clé API (Trousseau).
/// En développement, les variables d'environnement HOMEY / HOMEY_API_KEY (ou HOMEY_URL / HOMEY_TOKEN) priment.
enum Credentials {
    struct Value {
        let url: URL
        let token: String
        let fromEnvironment: Bool
    }

    private static let urlKey = "homeyURL"
    private static let service = "Lucarne"
    private static let account = "homey-api-key"

    static func load() -> Value? {
        let env = ProcessInfo.processInfo.environment
        if let urlText = env["HOMEY_URL"] ?? env["HOMEY"],
           let token = env["HOMEY_TOKEN"] ?? env["HOMEY_API_KEY"],
           let url = HomeyClient.normalizedURL(from: urlText), !token.isEmpty {
            return Value(url: url, token: token, fromEnvironment: true)
        }
        guard let urlText = UserDefaults.standard.string(forKey: urlKey),
              let url = HomeyClient.normalizedURL(from: urlText),
              let token = readToken()
        else { return nil }
        return Value(url: url, token: token, fromEnvironment: false)
    }

    static var storedURLText: String { UserDefaults.standard.string(forKey: urlKey) ?? "" }

    static func save(url: URL, token: String) throws {
        UserDefaults.standard.set(url.absoluteString, forKey: urlKey)
        try writeToken(token)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: urlKey)
        SecItemDelete(baseQuery as CFDictionary)
    }

    // MARK: Trousseau

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func readToken() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeToken(_ token: String) throws {
        let data = Data(token.utf8)
        let status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = baseQuery
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            "Impossible d'enregistrer la clé dans le Trousseau (\(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"))."
        }
    }
}
