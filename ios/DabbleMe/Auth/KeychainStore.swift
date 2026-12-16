import Foundation
import Security

struct OAuthTokens: Codable, Sendable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?

    var isNearExpiry: Bool {
        guard let expiresAt else { return false }
        return expiresAt < Date().addingTimeInterval(60)
    }
}

/// Tokens live in the Keychain (this device only, available after first unlock so
/// background refreshes work), never in UserDefaults.
///
/// They're kept in the App Group's keychain access group, so the Share extension (Dabble Me in
/// the Share Sheet) signs in with the app's tokens. Builds before the Share extension kept them
/// in the app's own access group under another service name: `load` moves them over the first
/// time, and falls back to them if the group can't be written (an entitlement missing), so no
/// one is signed out by the move.
enum KeychainStore {
    /// The App Group (also in WidgetSnapshot.appGroup): an app group's name works as a keychain
    /// access group for every target that has the group.
    static let accessGroup = "group.me.dabble.ios"
    private static let service = "me.dabble.ios.oauth.shared"
    private static let legacyService = "me.dabble.ios.oauth"
    private static let account = "tokens"

    private static var sharedQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
        ]
    }

    /// Where the app kept them before (its own access group, the default one).
    private static var legacyQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> OAuthTokens? {
        if let tokens = read(sharedQuery) { return tokens }
        guard let legacy = read(legacyQuery) else { return nil }
        // Moved once; left where it was if the shared group can't take it.
        if write(legacy, to: sharedQuery) { SecItemDelete(legacyQuery as CFDictionary) }
        return legacy
    }

    static func save(_ tokens: OAuthTokens) {
        if write(tokens, to: sharedQuery) {
            SecItemDelete(legacyQuery as CFDictionary)
        } else {
            _ = write(tokens, to: legacyQuery)
        }
    }

    static func delete() {
        SecItemDelete(sharedQuery as CFDictionary)
        SecItemDelete(legacyQuery as CFDictionary)
    }

    private static func read(_ base: [String: Any]) -> OAuthTokens? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(OAuthTokens.self, from: data)
    }

    private static func write(_ tokens: OAuthTokens, to base: [String: Any]) -> Bool {
        guard let data = try? JSONEncoder().encode(tokens) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        return SecItemAdd(base.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
