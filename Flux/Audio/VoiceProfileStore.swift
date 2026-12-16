import Foundation
import LocalAuthentication
import Security

/// Keep the voice template out of preferences, logs, the journal and provider prompts.
struct VoiceProfileStore {
    let account: String

    static var current: Self {
        #if DEBUG
        if let profile = Paths.profile { return Self(account: "Debug-" + profile) }
        #endif
        return Self(account: "Local voice")
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.paulomoguerra.flux.voice-profile.v1",
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    func load() throws -> SpeakerProfile? {
        var search = query
        let context = LAContext()
        context.interactionNotAllowed = true
        search[kSecUseAuthenticationContext as String] = context
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let profile = try? JSONDecoder().decode(SpeakerProfile.self, from: data),
              profile.isValid else { throw SpeakerProfile.Problem.storage }
        return profile
    }

    func save(_ profile: SpeakerProfile) throws {
        guard profile.isValid else { throw SpeakerProfile.Problem.missingProfile }
        let attributes: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: try JSONEncoder().encode(profile)
        ]
        let status = SecItemAdd(query.merging(attributes) { _, value in value } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess else { throw SpeakerProfile.Problem.storage }
        } else if status != errSecSuccess { throw SpeakerProfile.Problem.storage }
    }

    func delete() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw SpeakerProfile.Problem.storage }
    }
}
