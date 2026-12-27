// Where the session is kept. The Keychain in the app; tests use a fake.

import Foundation
#if canImport(Security)
import Security
#endif

public protocol SecretStore: Sendable {
    /// nil when nothing is kept. Throws when that cannot be told.
    func read() throws -> Data?
    func write(_ data: Data) throws
    /// Deleting nothing is fine.
    func delete() throws
}

public struct SecretStoreError: Error, Equatable, Sendable {
    public var message: String
    public init(message: String) { self.message = message }
}

#if canImport(Security)
/// One item in the login keychain. Not the data protection keychain, which
/// refuses an app without a team signature, and so every local debug build.
/// Never synchronized to iCloud: an item is only when it asks to be.
public struct KeychainStore: SecretStore {
    let service: String
    let label: String
    let thisDeviceOnly: Bool

    /// `thisDeviceOnly` (iPhone): readable after the first unlock since a
    /// restart, so background work can use it, and never in a backup that
    /// another device can restore.
    public init(service: String, label: String = "Strength sign-in", thisDeviceOnly: Bool = false) {
        self.service = service
        self.label = label
        self.thisDeviceOnly = thisDeviceOnly
    }

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "session"]
    }

    public func read() throws -> Data? {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return found as? Data
    }

    public func write(_ data: Data) throws {
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        var new = item
        new[kSecValueData] = data
        new[kSecAttrLabel] = label
        if thisDeviceOnly { new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
        try check(SecItemAdd(new as CFDictionary, nil))
    }

    public func delete() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error"
        throw SecretStoreError(message: "\(text) (\(status))")
    }
}
#endif
