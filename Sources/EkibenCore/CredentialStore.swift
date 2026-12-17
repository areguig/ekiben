import Foundation
import Security

/// Ekiben-owned credential references. Background reads never display authentication prompts.
public struct CredentialStore: Sendable {
    private let service: String
    /// Ekiben's own Keychain service unless told otherwise; widgets' commands read only that one.
    public init(service: String = "app.ekiben.credentials") { self.service = service }

    public static func validReference(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$"#, options: .regularExpression) != nil
    }

    public func save(_ value: String, as reference: String) throws {
        guard Self.validReference(reference), !value.isEmpty else {
            throw StoreError.invalid(["Use a reference of 1–80 letters, digits, dots, underscores or dashes, and a nonempty credential."])
        }
        let query = item(reference)
        let update = [kSecValueData as String: Data(value.utf8)] as CFDictionary
        let status = SecItemUpdate(query as CFDictionary, update)
        if status == errSecItemNotFound {
            var added = query
            added[kSecValueData as String] = Data(value.utf8)
            added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            try check(SecItemAdd(added as CFDictionary, nil), reference: reference)
        } else { try check(status, reference: reference) }
    }

    public func remove(_ reference: String) throws {
        guard Self.validReference(reference) else { throw StoreError.invalid(["Invalid credential reference"] ) }
        let status = SecItemDelete(item(reference) as CFDictionary)
        if status != errSecItemNotFound { try check(status, reference: reference) }
    }

    public func references() throws -> [String] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status, reference: "list")
        return (result as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    public func resolve(_ bindings: [String: String]) throws -> [String: String] {
        var values: [String: String] = [:]
        for (name, reference) in bindings {
            guard name.range(of: #"^[A-Z_][A-Z0-9_]{0,79}$"#, options: .regularExpression) != nil,
                  Self.validReference(reference) else { throw StoreError.invalid(["Invalid credential binding"] ) }
            var query = item(reference)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
            var result: CFTypeRef?
            try check(SecItemCopyMatching(query as CFDictionary, &result), reference: reference)
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else {
                throw StoreError.invalid(["Credential ‘\(reference)’ is empty or unreadable. Save it in Settings → Keys."])
            }
            values[name] = value
        }
        return values
    }

    private func item(_ reference: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: reference]
    }

    private func check(_ status: OSStatus, reference: String) throws {
        guard status == errSecSuccess else {
            throw StoreError.invalid(["Credential ‘\(reference)’ is unavailable (Keychain status \(status)). Save or unlock it in Settings → Keys."])
        }
    }
}
