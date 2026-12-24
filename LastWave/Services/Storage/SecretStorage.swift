import Foundation
import Security

/// One value kept outside the app's files. Tests pass closures over memory instead.
struct SecretStorage: Sendable {
    /// Nil when nothing was saved yet; throws when the value cannot be read right now.
    var load: @Sendable () throws -> Data?
    var save: @Sendable (Data) throws -> Void

    static func keychain(service: String) -> SecretStorage {
        @Sendable func query() -> [CFString: Any] {
            [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "default"]
        }
        @Sendable func check(_ status: OSStatus) throws {
            guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        return SecretStorage(
            load: {
                var search = query()
                search[kSecReturnData] = true
                var result: CFTypeRef?
                let status = SecItemCopyMatching(search as CFDictionary, &result)
                if status == errSecItemNotFound { return nil }
                try check(status)
                return result as? Data
            },
            save: { data in
                // Readable while locked, so background playback can still reach the addons.
                let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
                let status = SecItemUpdate(query() as CFDictionary, values as CFDictionary)
                if status == errSecItemNotFound {
                    try check(SecItemAdd(query().merging(values) { $1 } as CFDictionary, nil))
                } else {
                    try check(status)
                }
            }
        )
    }
}
