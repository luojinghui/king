import Foundation
import Security
import KingServices
import FileOneCore

/// A single generic password in the user's login keychain. Security calls may block on user consent.
actor ChatAPIKeychain {
    private struct Entry: Codable {
        let baseURL: String
        let model: String
        let apiKey: String
    }

    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.xylink.fileone.chat-api",
        kSecAttrAccount as String: "King"
    ]

    func load() throws -> ChatAPIConfiguration? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        let entry = try JSONDecoder().decode(Entry.self, from: data)
        return try ChatAPIConfiguration(baseURL: entry.baseURL, model: entry.model, apiKey: entry.apiKey)
    }

    func save(_ configuration: ChatAPIConfiguration?) throws {
        guard let config = configuration else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
            return
        }
        let entry = Entry(baseURL: config.baseURL, model: config.model, apiKey: config.apiKey)
        let data = try JSONEncoder().encode(entry)
        let value = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "King AI API"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    private struct Failure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { L("Could not access the Keychain (\(status)). Check permissions and try again.", zh: "无法访问钥匙串（\(status)），请检查权限后重试。") }
    }
}
