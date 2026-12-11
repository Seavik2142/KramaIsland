import Foundation
import Security

/// Uses the existing service/account so installed profiles keep their macOS access controls.
struct FaceProfileKeychain {
    static let owner = FaceProfileKeychain(query: [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.kramaisland.facescan.biometrics",
        kSecAttrAccount as String: "primary-owner"
    ])

    let query: [String: Any]

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func save(_ data: Data) throws {
        let values = [kSecValueData as String: data]
        try Self.upsert(update: {
            SecItemUpdate(query as CFDictionary, values as CFDictionary)
        }, insert: {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrLabel as String] = "KramaIsland Face Scan Biometrics"
            return SecItemAdd(item as CFDictionary, nil)
        })
    }

    static func upsert(update: () -> OSStatus, insert: () -> OSStatus) throws {
        let status = update()
        guard status == errSecItemNotFound else { return try check(status) }
        let added = insert()
        // Another process may have created the item between the update and insert.
        try check(added == errSecDuplicateItem ? update() : added)
    }

    func load() throws -> Data? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try Self.check(status)
        guard let data = result as? Data else { throw CocoaError(.coderReadCorrupt) }
        return data
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try Self.check(status) }
    }
}
