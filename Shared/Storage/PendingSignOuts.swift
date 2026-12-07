import Foundation

/// An app's own sign-ins to sign out of on their installs: one being replaced, one whose connection was removed,
/// or one left over when connecting failed after signing in. The sign-out is tried at once; one that can't reach
/// its install (offline, say) is kept and tried again each time the app checks its connections, so a token with
/// the person's whole role is never left live on an install with nothing on the device holding it. Tokens stay in
/// the vault, and only the addresses, which aren't secret, go in UserDefaults.
/// Unchecked only for UserDefaults, which Apple documents as safe to use from any thread.
struct PendingSignOuts: @unchecked Sendable {
    let vault: TokenVault
    let defaults: UserDefaults
    let session: URLSession

    private static let key = "pendingSignOuts"

    /// Signs a token out on its install, keeping it to try again if the install can't be reached.
    func signOut(baseURL: URL, token: String) async {
        if await tryOnce(baseURL: baseURL, token: token) { return }
        let id = UUID().uuidString
        do { try vault.setToken(token, for: Self.account(id)) } catch { return }
        var pending = list
        pending[id] = baseURL.absoluteString
        defaults.set(pending, forKey: Self.key)
    }

    /// Tries every kept sign-out again, forgetting each one that worked or whose token is already gone.
    func retry() async {
        for (id, address) in list {
            guard let baseURL = URL(string: address), let token = vault.token(for: Self.account(id)) else {
                forget(id)
                continue
            }
            if await tryOnce(baseURL: baseURL, token: token) { forget(id) }
        }
    }

    var isEmpty: Bool { list.isEmpty }

    private var list: [String: String] { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    private func forget(_ id: String) {
        vault.removeToken(for: Self.account(id))
        var pending = list
        pending[id] = nil
        defaults.set(pending, forKey: Self.key)
    }

    /// True once the token is signed out, or turned away as already gone.
    private func tryOnce(baseURL: URL, token: String) async -> Bool {
        do throws(RunlightError) {
            try await RunlightClient(baseURL: baseURL, token: token, session: session).deleteToken()
            return true
        } catch {
            return error.isTokenRejected || error.status == 404
        }
    }

    private static func account(_ id: String) -> String { "signout/\(id)" }
}
