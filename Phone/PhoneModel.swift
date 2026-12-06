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

    let store: ConnectionStore
    private let vault: TokenVault
    let session: URLSession
    let now: @Sendable () -> Date

    init(store: ConnectionStore = .standard, vault: TokenVault = Keychain(), session: URLSession = .shared, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.vault = vault
        self.session = session
        self.now = now
        connections = store.loadConnections().map { connection in
            ConnectionState(
                connection: connection, sites: store.cached([Site].self, Connecting.sitesKey(connection.id)) ?? [],
                status: vault.token(for: VaultAccount.read(connection.id)) == nil ? .tokenMissing : .ok
            )
        }
    }

    var isEmpty: Bool { connections.isEmpty }

    func client(for id: UUID) -> RunlightClient? {
        guard let state = connections.first(where: { $0.id == id }), let token = vault.token(for: VaultAccount.read(id)) else { return nil }
        return RunlightClient(baseURL: state.connection.baseURL, token: token, session: session)
    }

    /// The site in the web dashboard, on today.
    func dashboardURL(_ key: SiteKey) -> URL? {
        connections.first { $0.id == key.connection }.flatMap { Connecting.dashboardURL(base: $0.connection.baseURL, site: key.site, period: .today) }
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
            status = Connecting.status(for: error)
        }
        update(id) { state in
            state.status = status
            state.lastChecked = now()
        }
        persist()
    }

    /// Asks every install again, side by side.
    func checkAll() async {
        refreshing = true
        defer { refreshing = false }
        await withTaskGroup(of: Void.self) { group in
            for id in connections.map(\.id) {
                group.addTask { await self.check(id) }
            }
        }
    }

    /// Forgets a connection: its token and its cached details. The token itself stays valid on the
    /// install until it's deleted there.
    func remove(_ id: UUID) {
        vault.removeToken(for: VaultAccount.read(id))
        store.removeCache(for: id)
        connections.removeAll { $0.id == id }
        persist()
    }

    // MARK: Helpers

    private func saveToken(_ token: String, for id: UUID) throws(ConnectError) {
        do {
            try vault.setToken(token, for: VaultAccount.read(id))
        } catch {
            throw ConnectError(field: .token, message: "Couldn't save the token in the Keychain (\(error)).")
        }
    }

    private func update(_ id: UUID, _ change: (inout ConnectionState) -> Void) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        change(&connections[index])
    }

    private func persist() {
        try? store.saveConnections(connections.map(\.connection))
    }
}
