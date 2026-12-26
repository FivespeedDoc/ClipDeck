import Foundation
import Security

/// Call on the storage queue only in response to a user action. macOS may
/// request authorization, especially after an ad hoc signed app is rebuilt.
protocol VaultPasswordStore {
    func save(_ password: String, for vaultID: String) throws
    func load(for vaultID: String) throws -> String?
    func remove(for vaultID: String) throws
}

struct KeychainPasswordStore: VaultPasswordStore {
    struct Failure: Error {
        let status: OSStatus
    }

    private func item(for vaultID: String) throws -> [CFString: Any] {
        // Account and service are visible metadata. Use a nonsecret per-vault ID.
        guard let appID = Bundle.main.bundleIdentifier, !appID.isEmpty,
              !vaultID.isEmpty, !vaultID.utf8.contains(0) else { throw Failure(status: errSecParam) }
        // This ad hoc build has no provisioned keychain access group (TN3137).
        // Use the local file-based keychain and keep the default app ACL.
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: appID + ".vault-password",
            kSecAttrAccount: vaultID,
            kSecUseDataProtectionKeychain: false,
            kSecAttrSynchronizable: false
        ]
    }

    func save(_ password: String, for vaultID: String) throws {
        do {
            try insert(password, for: vaultID)
        } catch let failure as Failure where failure.status == errSecDuplicateItem {
            // Never write a secret into a preexisting item with an unknown ACL.
            guard let saved = try load(for: vaultID),
                  saved.utf8.elementsEqual(password.utf8) else { throw failure }
        }
    }

    /// Succeeds only if this invocation created a new item.
    func insert(_ password: String, for vaultID: String) throws {
        var attributes = try item(for: vaultID)
        guard password.utf8.count <= 1024, password.count >= 8 else { throw Failure(status: errSecParam) }
        var data = Data(password.utf8)
        defer {
            attributes[kSecValueData] = nil
            data.resetBytes(in: data.indices)
        }
        attributes[kSecAttrLabel] = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
        attributes[kSecValueData] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func load(for vaultID: String) throws -> String? {
        var query = try item(for: vaultID)
        query[kSecMatchLimit] = kSecMatchLimitOne
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard var data = result as? Data else { throw Failure(status: errSecDecode) }
        result = nil
        defer { data.resetBytes(in: data.indices) }
        guard data.count <= 1024, let password = String(data: data, encoding: .utf8),
              password.count >= 8 else { throw Failure(status: errSecDecode) }
        return password
    }

    func remove(for vaultID: String) throws {
        var query = try item(for: vaultID)
        query[kSecMatchLimit] = kSecMatchLimitOne
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
