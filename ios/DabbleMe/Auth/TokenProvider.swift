import Foundation

/// Owns the OAuth tokens. Refreshes are coalesced so parallel requests that all see
/// an expired token trigger a single refresh (Doorkeeper rotates refresh tokens).
///
/// The app and its Share extension hold the same tokens (KeychainStore's shared group), and
/// either may refresh them. Each reads the Keychain before using or refreshing its copy, so it
/// never sends a refresh token the other already spent: a spent one sent again is taken for a
/// stolen copy, and the server signs the whole sign-in out (OauthRefreshReuse). If both refresh
/// at the same moment anyway, the server refuses the second (a reuse within its grace), and the
/// loser takes the winner's tokens from the Keychain instead of signing out.
actor TokenProvider {
    private var tokens: OAuthTokens?
    private var refreshTask: Task<OAuthTokens, Error>?
    /// Bumped on sign-in and sign-out. A refresh that started in an earlier session must not
    /// write its result back (that would restore a signed-out session or clobber a new one).
    private var generation = 0
    private var onSignedOut: (@MainActor @Sendable () -> Void)?

    init() {
        tokens = KeychainStore.load()
    }

    var isSignedIn: Bool { tokens != nil }

    /// Which sign-in this is: a request belongs to the one it started in (`APIClient.send`).
    var session: Int { generation }

    func setSignedOutHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
        onSignedOut = handler
    }

    func accessToken() async throws -> String {
        adoptStoredTokens()
        guard let tokens else { throw APIError.signedOut }
        if tokens.isNearExpiry, tokens.refreshToken != nil {
            return try await refresh().accessToken
        }
        return tokens.accessToken
    }

    func refresh() async throws -> OAuthTokens {
        if let refreshTask { return try await refreshTask.value }
        // The other process refreshed since we last looked: its tokens are the live ones.
        let held = tokens
        adoptStoredTokens()
        if let tokens, tokens != held, !tokens.isNearExpiry { return tokens }
        guard let refreshToken = tokens?.refreshToken else {
            expire()
            throw APIError.signedOut
        }

        let startedIn = generation
        let task = Task { () throws -> OAuthTokens in
            do {
                return try await OAuthEndpoints.refresh(refreshToken)
            } catch APIError.signedOut {
                // Refused: maybe the other process (the app or the Share extension) spent this
                // refresh token a moment ago with the same copy. The server only refuses a reuse
                // that close together; the winner's tokens are about to be in the Keychain.
                if let rotated = await Self.rotatedElsewhere(spent: refreshToken) { return rotated }
                throw APIError.signedOut
            }
        }
        refreshTask = task
        defer { if generation == startedIn { refreshTask = nil } }
        do {
            let fresh = try await task.value
            guard generation == startedIn else { throw APIError.signedOut }
            save(fresh)
            return fresh
        } catch APIError.signedOut {
            if generation == startedIn { expire() }
            throw APIError.signedOut
        }
    }

    /// Tokens the other process saved after refreshing with `spent`, if they show up in the
    /// Keychain within a few seconds (its refresh may still be on its way back).
    private static func rotatedElsewhere(spent: String) async -> OAuthTokens? {
        for attempt in 0..<8 {
            if let stored = KeychainStore.load(), stored.refreshToken != spent { return stored }
            if attempt < 7 { try? await Task.sleep(for: .milliseconds(400)) }
        }
        return nil
    }

    /// Starts a new session with tokens from sign-in.
    func signIn(with fresh: OAuthTokens) {
        startNewGeneration()
        save(fresh)
    }

    /// Clears tokens locally and returns the access token so the caller can revoke it.
    func clear() -> String? {
        startNewGeneration()
        let old = tokens?.accessToken
        tokens = nil
        KeychainStore.delete()
        return old
    }

    /// Takes the Keychain's tokens when they differ from ours (the Share extension, or the app,
    /// refreshed them). Nothing in the Keychain changes nothing here: signing out is this
    /// process's own doing, and a Keychain that can't be read yet mustn't sign anyone out.
    private func adoptStoredTokens() {
        guard let stored = KeychainStore.load(), stored != tokens else { return }
        tokens = stored
    }

    private func save(_ fresh: OAuthTokens) {
        tokens = fresh
        KeychainStore.save(fresh)
    }

    private func startNewGeneration() {
        generation += 1
        refreshTask = nil
    }

    /// The server no longer accepts our tokens (password changed, app revoked on /security, ...).
    private func expire() {
        _ = clear()
        if let onSignedOut {
            Task { @MainActor in onSignedOut() }
        }
    }
}
