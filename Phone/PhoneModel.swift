import AuthenticationServices
import Foundation
import Observation

/// Everything the iPhone app's screens read: the connected installs and their sites. Connecting
/// runs the same checks as the Mac app (Shared/Models/Connecting.swift), with the same messages.
@MainActor
@Observable
final class PhoneModel {
    private(set) var connections: [ConnectionState] = []
    /// True while every connection is being asked again, as on pull to refresh.
    private(set) var refreshing = false

    /// The period the screens show, kept between launches.
    var period: Period = .today {
        didSet { defaults.set(period.rawValue, forKey: "period") }
    }
    /// The last good numbers for each period and site, kept on disk so the app opens with them.
    var snapshots: [Period: [SiteKey: SiteSnapshot]] = [:]
    /// Each site's icon, as fetched, and when it was asked for (an empty Data means it has none).
    var icons: [SiteKey: IconEntry] = [:]
    /// Who's on now and the top pages and sources, for sites that have been opened. Memory only.
    var details: [SiteKey: SiteDetail] = [:]
    /// Why a site's last fetch failed, until one works.
    var failures: [SiteKey: RunlightError] = [:]
    /// True while the network is down; the numbers stay.
    var offline = false

    let store: ConnectionStore
    let defaults: UserDefaults
    private let vault: TokenVault
    let session: URLSession
    let now: @Sendable () -> Date

    /// Whether the app leaves its sites and numbers for its widgets. Off for scratch runs, which must never touch
    /// the real ones.
    var sharesWithWidgets = true

    init(store: ConnectionStore = .standard, vault: TokenVault = Keychain(accessGroup: WidgetShelf.keychainGroup), session: URLSession = RunlightClient.cookieless, defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.vault = vault
        self.session = session
        self.defaults = defaults
        self.now = now
        period = Period(rawValue: defaults.string(forKey: "period") ?? "") ?? .today
        // The Keychain outlives an app, while its files and settings go with it, so a reinstall would find the tokens
        // of the copy that was deleted, which nothing here could use or sign out. The first launch with no connections
        // saved clears them; an update keeps its file, and its tokens.
        if !defaults.bool(forKey: "launched") {
            if !store.hasSavedConnections { vault.removeAll() }
            defaults.set(true, forKey: "launched")
        }
        connections = store.loadConnections().map { connection in
            ConnectionState(
                connection: connection, sites: store.cached([Site].self, Connecting.sitesKey(connection.id)) ?? [],
                status: vault.token(for: VaultAccount.read(connection.id)) == nil ? .tokenMissing : .ok
            )
        }
        loadCache()
    }

    var isEmpty: Bool { connections.isEmpty }

    func client(for id: UUID) -> RunlightClient? {
        guard let state = connections.first(where: { $0.id == id }), let token = vault.token(for: VaultAccount.read(id)) else { return nil }
        return RunlightClient(baseURL: state.connection.baseURL, token: token, session: session)
    }

    // MARK: Connecting

    /// Checks an address and a token and, when both are right, saves the connection: the token in
    /// the Keychain, the rest on disk. Reports each step so the button can say what it's doing.
    @discardableResult
    func connect(address: String, token: String, progress: @MainActor (ConnectStep) -> Void = { _ in }) async throws(ConnectError) -> ConnectionState {
        let verified = try await Connecting.verify(address: address, token: token, session: session, progress: progress)
        if connections.contains(where: { $0.connection.baseURL == verified.baseURL }) { throw .alreadyConnected }

        let connection = Connection(id: UUID(), name: Connecting.name(for: verified.baseURL), baseURL: verified.baseURL, version: verified.info.version, addedAt: now())
        try saveToken(verified.token, for: connection.id)
        let state = ConnectionState(connection: connection, sites: verified.sites, status: .ok, token: verified.tokenInfo, lastChecked: now())
        connections.append(state)
        persist()
        store.cache(verified.sites, Connecting.sitesKey(connection.id))
        return state
    }

    /// Signs in to an install with Sign in with Runlight and connects it, as `connect` does with a pasted token.
    @discardableResult
    func signIn(address: String, anchor: ASPresentationAnchor, progress: @MainActor (ConnectStep) -> Void = { _ in }) async throws(ConnectError) -> ConnectionState {
        let found = try await Connecting.signIn(address: address, appName: Self.appName, session: session, anchor: anchor, progress: progress)
        do {
            return try await connect(address: found.baseURL.absoluteString, token: found.token, progress: progress)
        } catch {
            // The sign-in made a token on the install that nothing here keeps, so sign it out rather than leave it there.
            signOut(baseURL: found.baseURL, token: found.token)
            throw error
        }
    }

    /// Signs in to a connected install again, as after a new password, and keeps the new token.
    func signInAgain(_ id: UUID, anchor: ASPresentationAnchor) async throws(ConnectError) {
        guard let address = connections.first(where: { $0.id == id })?.connection.baseURL.absoluteString else { return }
        let previous = connections.first(where: { $0.id == id })?.token?.scope == .account ? client(for: id) : nil
        let found = try await Connecting.signIn(address: address, appName: Self.appName, session: session, anchor: anchor)
        do {
            try await replaceToken(id, with: found.token)
        } catch {
            signOut(baseURL: found.baseURL, token: found.token)
            throw error
        }
        // The sign-in it replaces was this app's own too, so it ends on the install rather than linger there.
        if let previous, previous.token != found.token { signOut(baseURL: previous.baseURL, token: previous.token) }
    }

    /// What the install calls this app on its consent page and in its list of tokens.
    static let appName = "Runlight for iPhone"

    /// Gives a connection a new token, after checking it against the same install. The old token
    /// stays until the new one is known to work.
    func replaceToken(_ id: UUID, with token: String) async throws(ConnectError) {
        guard let address = connections.first(where: { $0.id == id })?.connection.baseURL.absoluteString else { return }
        let verified = try await Connecting.verify(address: address, token: token, session: session)
        try saveToken(verified.token, for: id)
        update(id) { state in
            state.sites = verified.sites
            state.token = verified.tokenInfo
            state.status = .ok
            state.connection.version = verified.info.version
            state.lastChecked = now()
        }
        persist()
        store.cache(verified.sites, Connecting.sitesKey(id))
    }

    /// Asks the install again: is it there, does the token still work, which sites does it see.
    func check(_ id: UUID) async {
        guard let client = client(for: id) else {
            update(id) { $0.status = .tokenMissing }
            return
        }
        let before = connections.first { $0.id == id }?.status ?? .ok
        update(id) { $0.status = .checking }
        let status: ConnectionStatus
        do {
            let info = try await client.install()
            let tokenInfo = try await client.tokenInfo()
            let sites = try await client.sites()
            update(id) { state in
                state.connection.version = info.version
                state.token = tokenInfo
                state.sites = sites
            }
            store.cache(sites, Connecting.sitesKey(id))
            status = .ok
        } catch {
            // A check cut short, as when SwiftUI swaps the screen that started it, says nothing about the install.
            if Task.isCancelled {
                update(id) { $0.status = before }
                return
            }
            status = Connecting.status(for: error)
        }
        update(id) { state in
            state.status = status
            state.lastChecked = now()
        }
        persist()
    }

    /// Asks every install again, side by side. With `skippingFresh`, an install checked in the last
    /// minute (as one just connected) is left alone.
    func checkAll(skippingFresh: Bool = false) async {
        refreshing = true
        defer { refreshing = false }
        await PendingSignOuts(vault: vault, defaults: defaults, session: session).retry()
        let fresh = now().addingTimeInterval(-60)
        let ids = connections.filter { !skippingFresh || ($0.lastChecked ?? .distantPast) < fresh }.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask { await self.check(id) }
            }
        }
    }

    /// Whether a connection's token may add and change goals, funnels, and links: a manage token, or a sign-in
    /// by anyone above a viewer. The install has the last word and answers 403 otherwise.
    func canEdit(_ id: UUID) -> Bool {
        guard let info = connections.first(where: { $0.id == id })?.token else { return false }
        switch info.scope {
        case .manage: return true
        case .account: return info.role != "viewer"
        default: return false
        }
    }

    /// Forgets a connection: its token and its cached details. The token itself stays valid on the
    /// install until it's deleted there.
    /// Signs one of this app's own sign-ins out on its install, now or, if it can't be reached, at a later check.
    func signOut(baseURL: URL, token: String) {
        let pending = PendingSignOuts(vault: vault, defaults: defaults, session: session)
        Task { await pending.signOut(baseURL: baseURL, token: token) }
    }

    func remove(_ id: UUID) {
        // A sign-in is this app's own, so it signs out on the install too rather than linger there.
        if connections.first(where: { $0.id == id })?.token?.scope == .account, let client = client(for: id) {
            signOut(baseURL: client.baseURL, token: client.token)
        }
        vault.removeToken(for: VaultAccount.read(id))
        store.removeCache(for: id)
        connections.removeAll { $0.id == id }
        for period in Period.allCases { snapshots[period] = snapshots[period]?.filter { $0.key.connection != id } }
        icons = icons.filter { $0.key.connection != id }
        details = details.filter { $0.key.connection != id }
        failures = failures.filter { $0.key.connection != id }
        persist()
        shareWithWidgets()
    }

    // MARK: Helpers

    private func saveToken(_ token: String, for id: UUID) throws(ConnectError) {
        do {
            try vault.setToken(token, for: VaultAccount.read(id))
        } catch {
            throw ConnectError(field: .token, message: "Couldn't save the token in the Keychain (\(error)).")
        }
    }

    func update(_ id: UUID, _ change: (inout ConnectionState) -> Void) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        change(&connections[index])
    }

    private func persist() {
        try? store.saveConnections(connections.map(\.connection))
    }
}
