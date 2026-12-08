import Foundation
import Security

/// The app's original access group stays first. Only these explicitly addressed items
/// belong to the additional access group granted to the host and share extension.
nonisolated struct ShareModelKeychain {
    let service: String
    let account: String

    struct Item {
        let data: Data
        let version: Data
    }

    private func query() throws -> [String: Any] {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "PalmiShareModelKeychainGroup") as? String,
              !group.isEmpty, !group.contains("$") else { throw ShareModelError.credentialsUnavailable }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: account,
                kSecAttrAccessGroup as String: group, kSecAttrSynchronizable as String: false]
    }

    func read() throws -> Item? {
        var q = try query()
        q[kSecReturnData as String] = true
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let attrs = value as? [String: Any],
              let data = attrs[kSecValueData as String] as? Data,
              let version = attrs[kSecAttrGeneric as String] as? Data else { throw ShareModelError.credentialsUnavailable }
        return Item(data: data, version: version)
    }

    /// A refresh result may replace only the exact credential used by its request.
    func write(_ data: Data, replacing version: Data? = nil) throws {
        var q = try query()
        if let version { q[kSecAttrGeneric as String] = version }
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrGeneric as String: Data(UUID().uuidString.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound, version == nil {
            status = SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ShareModelError.credentialsUnavailable }
    }

    func remove() throws {
        let status = SecItemDelete(try query() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ShareModelError.credentialsUnavailable }
    }
}
