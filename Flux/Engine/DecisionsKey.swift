import Foundation
import Security
import LocalAuthentication

/// Private to the signed app. Only the Decisions client reads this credential.
enum DecisionsKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.paulomoguerra.flux.decisions",
         kSecAttrAccount as String: "OpenAI Decisions"]
    }

    static var installed: Bool {
        var search = query
        search[kSecReturnAttributes as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        search[kSecUseAuthenticationContext as String] = context
        return SecItemCopyMatching(search as CFDictionary, nil) == errSecSuccess
    }

    private static func normalize(_ raw: String) throws -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["export OPENAI_API_KEY=", "OPENAI_API_KEY=", "Bearer "] where key.hasPrefix(prefix) {
            key = String(key.dropFirst(prefix.count))
        }
        key = key.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“” ").union(.whitespacesAndNewlines))
        guard key.hasPrefix("sk-"), key.count >= 20, key.count < 1024,
              key.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { throw Failure.invalid }
        return key
    }

    static func save(_ data: Data) throws {
        guard let raw = String(data: data, encoding: .utf8) else { throw Failure.invalid }
        let key = try normalize(raw)
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        let result = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        if result == errSecDuplicateItem {
            guard SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess else { throw Failure.storage }
        } else if result != errSecSuccess { throw Failure.storage }
    }

    static func read() throws -> String {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw Failure.storage }
        return try normalize(key)
    }

    enum Failure: Error { case invalid, storage }
}
