import Foundation
import Security

public protocol CloudCredentialStore: Sendable {
    func credential(configurationID: UUID) throws -> String?
}

public struct KeychainCloudCredentials: CloudCredentialStore {
    public static let service = "ThemeGrade.Provider"

    public init() {}

    public func credential(configurationID: UUID) throws -> String? {
        var query = selector(configurationID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data,
              let secret = String(data: bytes, encoding: .utf8) else {
            throw CloudPlannerError.credentialStore(status == errSecSuccess ? errSecDecode : status)
        }
        return secret
    }

    /// Whether a key is stored, without reading the key itself.
    public func hasCredential(configurationID: UUID) -> Bool {
        SecItemCopyMatching(selector(configurationID) as CFDictionary, nil) == errSecSuccess
    }

    public func setCredential(_ secret: String, configurationID: UUID) throws {
        guard Self.isCredentialValue(secret) else { throw CloudPlannerError.authentication }
        let bytes = Data(secret.utf8)
        let selector = selector(configurationID)
        let outcome = SecItemUpdate(selector as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if outcome == errSecSuccess { return }
        guard outcome == errSecItemNotFound else { throw CloudPlannerError.credentialStore(outcome) }
        var add = selector
        add[kSecValueData as String] = bytes
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let created = SecItemAdd(add as CFDictionary, nil)
        if created == errSecDuplicateItem {
            let retried = SecItemUpdate(selector as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
            guard retried == errSecSuccess else { throw CloudPlannerError.credentialStore(retried) }
        } else if created != errSecSuccess {
            throw CloudPlannerError.credentialStore(created)
        }
    }

    public func removeCredential(configurationID: UUID) throws {
        let status = SecItemDelete(selector(configurationID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CloudPlannerError.credentialStore(status)
        }
    }

    static func isCredentialValue(_ value: String) -> Bool {
        (8...512).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    private func selector(_ configurationID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: configurationID.uuidString.lowercased(),
            kSecAttrSynchronizable as String: false
        ]
    }
}
