import Foundation
import Security

struct KeychainStore {
    struct StoreError: Error {
        let status: OSStatus
    }

    private let service = AppIdentity.bundleID

    func load(account: String) -> String? {
        var query = itemQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ value: String, account: String) throws {
        let query = itemQuery(account: account)
        let data = Data(value.utf8)
        let changes = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(query as CFDictionary, changes)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, changes) }
        }
        guard status == errSecSuccess else { throw StoreError(status: status) }
    }

    @discardableResult
    func delete(account: String) -> Bool {
        let status = SecItemDelete(itemQuery(account: account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private func itemQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
