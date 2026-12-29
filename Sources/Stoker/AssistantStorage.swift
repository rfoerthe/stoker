import Foundation
import Security

/// An API key belongs to the server it was entered for. Storing both together
/// keeps a key from ever being sent to an address that was changed later.
struct AssistantKey: Codable, Equatable {
    let server: String
    let key: String
}

/// Tests replace these closures, so they never touch the login keychain.
struct AssistantKeyStore {
    var read: @Sendable (_ provider: String) throws -> AssistantKey?
    var write: @Sendable (_ key: AssistantKey?, _ provider: String) throws -> Void

    static func keychain(service: String = "de.foerther.stoker.assistant") -> Self {
        @Sendable func item(_ provider: String) -> [CFString: Any] {
            [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: provider]
        }
        @Sendable func check(_ status: OSStatus, allowing accepted: OSStatus...) throws {
            guard status != errSecSuccess, !accepted.contains(status) else { return }
            throw Problem(SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)")
        }
        return Self(read: { provider in
            var query = item(provider)
            query[kSecReturnData] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            try check(status, allowing: errSecItemNotFound)
            return try (result as? Data).map { try JSONDecoder().decode(AssistantKey.self, from: $0) }
        }, write: { key, provider in
            // Replace the item instead of updating it. A new item always trusts
            // the running build, even if a differently signed one created the old.
            try check(SecItemDelete(item(provider) as CFDictionary), allowing: errSecItemNotFound)
            guard let key else { return }
            var entry = item(provider)
            entry[kSecAttrLabel] = "Stoker (\(provider))"
            entry[kSecValueData] = try JSONEncoder().encode(key)
            try check(SecItemAdd(entry as CFDictionary, nil))
        })
    }
}

/// Everything except the API key. Providers are identified by their raw value.
struct AssistantPreferences {
    static let providerKey = "assistantProvider"
    static let profilesKey = "assistantProfiles"
    let defaults: UserDefaults

    var provider: AssistantProvider? {
        defaults.string(forKey: Self.providerKey).flatMap(AssistantProvider.init(rawValue:))
    }

    func save(_ provider: AssistantProvider) {
        defaults.set(provider.rawValue, forKey: Self.providerKey)
    }

    func profile(_ provider: AssistantProvider) -> ChatProfile {
        var profile = ChatProfile(provider)
        guard let saved = defaults.dictionary(forKey: Self.profilesKey)?[provider.rawValue] as? Fields else { return profile }
        // The address of a hosted provider is fixed by the app.
        if provider.configurable || provider.tool != nil, let server = saved["server"] as? String { profile.server = server }
        if let choices = saved["choices"] as? [String], !choices.isEmpty { profile.choices = choices }
        if let model = saved["model"] as? String { profile.model = model }
        return profile
    }

    func save(_ profile: ChatProfile) {
        var profiles = defaults.dictionary(forKey: Self.profilesKey) ?? [:]
        profiles[profile.provider.rawValue] = ["server": profile.server, "model": profile.model, "choices": profile.choices] as Fields
        defaults.set(profiles, forKey: Self.profilesKey)
    }
}
