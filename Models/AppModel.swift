import AuthenticationServices
import Foundation
import Observation

/// Everything the views read: connections, their sites, and the numbers for each.
@MainActor
@Observable
final class AppModel {
    private(set) var connections: [ConnectionState] = [] {
        didSet {
            // A connection that starts working again catches up at once.
            for state in connections where state.status == .ok {
                if let before = oldValue.first(where: { $0.id == state.id }), before.status != .ok, before.status != .checking {
                    poller?.retry(connection: state.id)
                }
            }
        }
    }
    /// Whether Settings shows the Add Connection sheet. The popover sets it before opening Settings.
    var addingConnection = false

    /// The period the popover shows, kept between launches.
    var period: Period = .today {
        didSet {
            defaults.set(period.rawValue, forKey: "period")
            poller?.reconcile()
        }
    }
    /// The order sites were dragged into in Settings, as storage keys. Sites not in it follow, in the install's order.
    var siteOrder: [SiteKey] = [] {
        didSet { defaults.set(siteOrder.map(\.storageKey), forKey: "siteOrder") }
    }
    /// The site being dragged in Settings, shown as a placeholder while the others move around it.
    var draggingSite: SiteKey?
    /// Whether the popover lists sites in that order rather than busiest first.
    var usesCustomOrder = false {
        didSet { defaults.set(usesCustomOrder, forKey: "customSiteOrder") }
    }
    /// Spike alert settings, kept as one value.
    var alertSettings = AlertSettings() {
        didSet {
            if let data = try? JSONEncoder().encode(alertSettings) { defaults.set(data, forKey: "alerts") }
            if alertSettings.enabled != oldValue.enabled || alertSettings.mutedSites != oldValue.mutedSites { poller?.reconcile() }
            if !alertSettings.enabled { spikes = [:] }
        }
    }
    /// macOS said no when asked for notifications, so Settings shows where to allow them.
    var notificationsRefused = false
    /// What spike alerts are measured against, per site.
    var baselines: [SiteKey: Baseline] = [:]
    /// Today's sources and conversions per goal, counted every few minutes for the last two hours.
    @ObservationIgnored var sourceHistory: [SiteKey: [Tally]] = [:]
    @ObservationIgnored var goalHistory: [SiteKey: [Tally]] = [:]
    /// Sites spiking now, for the badge on their rows.
    var spikes: [SiteKey: Spike] = [:]
    /// When each site last alerted, per kind, so one spike doesn't alert again for two hours.
    @ObservationIgnored var lastAlerts: [String: Date] = [:] {
        didSet { defaults.set(lastAlerts.mapValues(\.timeIntervalSince1970), forKey: "lastAlerts") }
    }
    /// The menu bar lamp lights after an alert, until the popover is opened.
    var spikeLit = false
    @ObservationIgnored var notifier: any Notifier = SystemNotifier()
    /// Whether a site opens in Runlight's dashboard window, or else the default browser.
    var opensSitesInWindow = true {
        didSet { defaults.set(opensSitesInWindow, forKey: "openSitesInWindow") }
    }
    /// Told when a connection is removed, so its dashboard window can close.
    @ObservationIgnored var connectionRemoved: (UUID) -> Void = { _ in }
    /// What sits beside the icon in the menu bar: nothing, the total, or one pinned site.
    var menuBarDisplay: MenuBarDisplay = .total {
        didSet {
            defaults.set(menuBarDisplay.stored, forKey: "menuBar")
            if menuBarDisplay != oldValue { poller?.reconcile() }
        }
    }
    /// How often the numbers are fetched in the background, in minutes: 1, 2, 5, or 15.
    var refreshMinutes = 2 {
        didSet {
            defaults.set(refreshMinutes, forKey: "refreshMinutes")
            poller?.setRefresh(minutes: refreshMinutes)
        }
    }
    static let refreshChoices = [1, 2, 5, 15]
    /// The last good numbers for each period and site.
    var snapshots: [Period: [SiteKey: SiteSnapshot]] = [:]
    /// Why a site's last fetch failed, until one works.
    var failures: [SiteKey: RunlightError] = [:]
    /// Each site's icon, as fetched, and when it was last asked for (an empty Data means it has none).
    var icons: [SiteKey: IconEntry] = [:]
    /// Sites switched off in Settings: left out of the list, the totals, the menu bar, and polling.
    var hiddenSites: Set<SiteKey> = [] {
        didSet {
            defaults.set(hiddenSites.map(\.storageKey).sorted(), forKey: "hiddenSites")
            poller?.reconcile()
        }
    }
    /// The site opened up under its row, if any. Only one at a time.
    var expandedSite: SiteKey? {
        didSet { if expandedSite != oldValue { poller?.reconcile() } }
    }
    /// Live visitors and top pages and sources, fetched only for the site that's open.
    var details: [SiteKey: SiteDetail] = [:]
    /// Whether the popover is on screen. Live numbers are fetched only while it is.
    @ObservationIgnored private(set) var popoverVisible = false
    /// How many fetches are under way.
    var inFlight = 0 {
        didSet { settleRefreshing() }
    }
    /// Whether the refresh button turns: true while fetches are under way, and until none has run
    /// for a moment, so a round of quick staggered fetches reads as one refresh rather than a flicker.
    var isRefreshing = false
    @ObservationIgnored var settleTask: Task<Void, Never>?
    /// True while the network is down; numbers stay, greyed.
    var offline = false

    @ObservationIgnored var poller: Poller?
    @ObservationIgnored var conditions: SystemConditions?
    @ObservationIgnored var saveTasks: [String: Task<Void, Never>] = [:]

    let store: ConnectionStore
    /// Where choices like the period and hidden sites are kept; tests pass their own.
    let defaults: UserDefaults
    private let vault: TokenVault
    let session: URLSession
    let now: @Sendable () -> Date

    init(store: ConnectionStore = .standard, vault: TokenVault = Keychain(), session: URLSession = RunlightClient.cookieless, defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.defaults = defaults
        period = Period(rawValue: defaults.string(forKey: "period") ?? "") ?? .today
        // An earlier version had only a switch for the total.
        menuBarDisplay = defaults.string(forKey: "menuBar").flatMap(MenuBarDisplay.init(stored:))
            ?? (defaults.object(forKey: "menuBarTotal") as? Bool == false ? .icon : .total)
        refreshMinutes = Self.refreshChoices.contains(defaults.integer(forKey: "refreshMinutes")) ? defaults.integer(forKey: "refreshMinutes") : 2
        siteOrder = (defaults.stringArray(forKey: "siteOrder") ?? []).compactMap(SiteKey.init(storageKey:))
        usesCustomOrder = defaults.bool(forKey: "customSiteOrder")
        opensSitesInWindow = defaults.object(forKey: "openSitesInWindow") as? Bool ?? true
        alertSettings = defaults.data(forKey: "alerts").flatMap { try? JSONDecoder().decode(AlertSettings.self, from: $0) } ?? AlertSettings()
        lastAlerts = ((defaults.dictionary(forKey: "lastAlerts") as? [String: Double]) ?? [:]).mapValues(Date.init(timeIntervalSince1970:))
        hiddenSites = Set((defaults.stringArray(forKey: "hiddenSites") ?? []).compactMap(SiteKey.init(storageKey:)))
        self.vault = vault
        self.session = session
        self.now = now
        connections = store.loadConnections().map { connection in
            ConnectionState(
                connection: connection, sites: store.cached([Site].self, Self.sitesKey(connection.id)) ?? [],
                status: vault.token(for: VaultAccount.read(connection.id)) == nil ? .tokenMissing : .ok
            )
        }
        loadCache()
        forgetManageTokens()
    }

    /// An earlier build edited sites with a manage token per site, kept in the Keychain. Editing
    /// now happens in the dashboard window, so any left over go.
    private func forgetManageTokens() {
        for state in connections {
            for site in state.sites {
                vault.removeToken(for: VaultAccount.manage(state.id, site: site.id))
            }
        }
    }

    var isEmpty: Bool { connections.isEmpty }

    /// Every site across every connection, in connection order and then the order set in Settings,
    /// switched off or not.
    var allSites: [(connection: ConnectionState, site: Site)] {
        connections.flatMap { state in orderedSites(state).map { (state, $0) } }
    }

    /// A connection's sites in the order dragged into in Settings; new ones go at the end.
    func orderedSites(_ state: ConnectionState) -> [Site] {
        let position = Dictionary(siteOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return state.sites.enumerated().sorted { a, b in
            let left = position[SiteKey(connection: state.id, site: a.element.id)] ?? Int.max
            let right = position[SiteKey(connection: state.id, site: b.element.id)] ?? Int.max
            return left != right ? left < right : a.offset < b.offset
        }.map(\.element)
    }

    /// Moves a site to where another one is, within its connection, and lists the popover in that order.
    func moveSite(_ moving: SiteKey, to target: SiteKey) {
        guard moving != target, moving.connection == target.connection,
              let state = connections.first(where: { $0.id == moving.connection }) else { return }
        var keys = orderedSites(state).map { SiteKey(connection: state.id, site: $0.id) }
        guard let from = keys.firstIndex(of: moving), let to = keys.firstIndex(of: target) else { return }
        keys.remove(at: from)
        keys.insert(moving, at: to)
        siteOrder = siteOrder.filter { $0.connection != state.id } + keys
        usesCustomOrder = true
    }

    /// The sites that are switched on.
    var shownSites: [(connection: ConnectionState, site: Site)] {
        allSites.filter { !hiddenSites.contains(SiteKey(connection: $0.connection.id, site: $0.site.id)) }
    }

    func isShown(_ key: SiteKey) -> Bool { !hiddenSites.contains(key) }

    func setShown(_ key: SiteKey, _ shown: Bool) {
        if !shown, expandedSite == key { expandedSite = nil }
        // A site switched off can't stay pinned.
        if !shown, menuBarDisplay == .site(key) { menuBarDisplay = .total }
        if shown { hiddenSites.remove(key) } else { hiddenSites.insert(key) }
    }

    /// The site whose live numbers should be fetched now: the open one, while the popover is up.
    var watchedSite: SiteKey? {
        guard popoverVisible, let key = openSite, isShown(key) else { return nil }
        return connections.contains { $0.id == key.connection && $0.sites.contains { $0.id == key.site } } ? key : nil
    }

    /// The only site shown, when there is just one: it stays open, since there's nothing to choose between.
    var onlySite: SiteKey? {
        let shown = shownSites
        guard shown.count == 1, let entry = shown.first else { return nil }
        return SiteKey(connection: entry.connection.id, site: entry.site.id)
    }

    /// The site whose detail shows: the only one, or the one clicked open.
    var openSite: SiteKey? { onlySite ?? expandedSite }

    func toggleExpanded(_ key: SiteKey) {
        guard onlySite == nil else { return }
        expandedSite = expandedSite == key ? nil : key
    }

    /// Escape folds an open site away before it closes the popover. Returns whether it did.
    func collapse() -> Bool {
        guard onlySite == nil, expandedSite != nil else { return false }
        expandedSite = nil
        return true
    }

    func setPopoverVisible(_ visible: Bool) {
        guard popoverVisible != visible else { return }
        popoverVisible = visible
        poller?.reconcile()
    }

    /// The site in the web dashboard, on the same period.
    func dashboardURL(_ key: SiteKey, open: String? = nil) -> URL? {
        connections.first { $0.id == key.connection }.flatMap { Self.dashboardURL(base: $0.connection.baseURL, site: key.site, period: period, open: open) }
    }

    /// The connection a dashboard address belongs to: the one whose address it starts with, the longest if several do.
    func connection(for url: URL) -> Connection? {
        connections.map(\.connection)
            .filter { DashboardPolicy.sameOrigin(url, $0.baseURL) && url.path.hasPrefix($0.baseURL.path) }
            .max { $0.baseURL.path.count < $1.baseURL.path.count }
    }

    static func dashboardURL(base: URL, site: String, period: Period, open: String? = nil) -> URL? {
        Connecting.dashboardURL(base: base, site: site, period: period, open: open)
    }

    func client(for id: UUID) -> RunlightClient? {
        guard let state = connections.first(where: { $0.id == id }), let token = vault.token(for: VaultAccount.read(id)) else { return nil }
        return RunlightClient(baseURL: state.connection.baseURL, token: token, session: session)
    }

    // MARK: Connecting

    /// Checks an address and a token and, when both are right, saves the connection: the token in
    /// the Keychain, the rest on disk. Reports each step so the button can say what it's doing.
    @discardableResult
    func connect(address: String, token rawToken: String, progress: @MainActor (ConnectStep) -> Void = { _ in }) async throws(ConnectError) -> ConnectionState {
        let verified = try await Connecting.verify(address: address, token: rawToken, session: session, progress: progress)
        if connections.contains(where: { $0.connection.baseURL == verified.baseURL }) { throw .alreadyConnected }

        let connection = Connection(id: UUID(), name: Self.name(for: verified.baseURL), baseURL: verified.baseURL, version: verified.info.version, addedAt: now())
        do {
            try vault.setToken(verified.token, for: VaultAccount.read(connection.id))
        } catch {
            throw ConnectError(field: .token, message: "Couldn't save the token in the Keychain (\(error)).")
        }
        let state = ConnectionState(connection: connection, sites: verified.sites, status: .ok, token: verified.tokenInfo, lastChecked: now())
        connections.append(state)
        persist()
        store.cache(verified.sites, Self.sitesKey(connection.id))
        poller?.reconcile()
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
    static let appName = "Runlight for Mac"

    /// Gives a connection a new token, after checking it against the same install. The old token
    /// stays until the new one is known to work.
    func replaceToken(_ id: UUID, with rawToken: String) async throws(ConnectError) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        let verified = try await Connecting.verify(address: connections[index].connection.baseURL.absoluteString, token: rawToken, session: session)
        do {
            try vault.setToken(verified.token, for: VaultAccount.read(id))
        } catch {
            throw ConnectError(field: .token, message: "Couldn't save the token in the Keychain (\(error)).")
        }
        connections[index].sites = verified.sites
        connections[index].token = verified.tokenInfo
        connections[index].status = .ok
        connections[index].connection.version = verified.info.version
        connections[index].lastChecked = now()
        persist()
        store.cache(verified.sites, Self.sitesKey(id))
        poller?.reconcile()
    }

    /// Asks the install again: is it there, does the token still work, which sites does it see.
    func test(_ id: UUID) async {
        await PendingSignOuts(vault: vault, defaults: defaults, session: session).retry()
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        guard let client = client(for: id) else {
            connections[index].status = .tokenMissing
            return
        }
        let before = connections[index].status
        connections[index].status = .checking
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
            store.cache(sites, Self.sitesKey(id))
            status = .ok
        } catch {
            status = Self.status(for: error)
        }
        update(id) { state in
            state.status = status
            state.lastChecked = now()
        }
        persist()
        poller?.reconcile()
        // It went failing, checking, then OK, which the status's own watch skips (a check passing is routine), so a
        // connection that works again here catches up now rather than waiting out its back-off.
        if status == .ok, before != .ok { poller?.retry(connection: id) }
    }

    /// Refreshes the site list only, for the six-hourly poll and after a 404 `unknown_site`.
    func refreshSites(_ id: UUID) async {
        guard let client = client(for: id) else { return }
        do {
            let sites = try await client.sites()
            update(id) { state in
                state.sites = sites
                state.status = .ok
            }
            store.cache(sites, Self.sitesKey(id))
            poller?.reconcile()
        } catch {
            update(id) { $0.status = Self.status(for: error) }
        }
    }

    /// Forgets a connection: its token, its details, and its cached numbers. The token itself stays
    /// valid on the install until it's deleted there.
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
        for site in connections.first(where: { $0.id == id })?.sites ?? [] {
            vault.removeToken(for: VaultAccount.manage(id, site: site.id))
        }
        store.removeCache(for: id)
        connections.removeAll { $0.id == id }
        for period in Period.allCases { snapshots[period] = snapshots[period]?.filter { $0.key.connection != id } }
        failures = failures.filter { $0.key.connection != id }
        icons = icons.filter { $0.key.connection != id }
        details = details.filter { $0.key.connection != id }
        if expandedSite?.connection == id { expandedSite = nil }
        hiddenSites = hiddenSites.filter { $0.connection != id }
        siteOrder = siteOrder.filter { $0.connection != id }
        if case .site(let pinned) = menuBarDisplay, pinned.connection == id { menuBarDisplay = .total }
        connectionRemoved(id)
        baselines = baselines.filter { $0.key.connection != id }
        spikes = spikes.filter { $0.key.connection != id }
        persist()
        poller?.reconcile()
    }

    // MARK: Helpers

    func update(_ id: UUID, _ change: (inout ConnectionState) -> Void) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        change(&connections[index])
    }

    private func persist() {
        try? store.saveConnections(connections.map(\.connection))
    }

    static func status(for error: RunlightError) -> ConnectionStatus { Connecting.status(for: error) }

    static func sitesKey(_ id: UUID) -> String { Connecting.sitesKey(id) }

    static func name(for baseURL: URL) -> String { Connecting.name(for: baseURL) }
}

/// What the menu bar shows beside the Runlight icon.
enum MenuBarDisplay: Hashable, Sendable {
    case icon
    case total
    /// One site's visitors.
    case site(SiteKey)

    var stored: String {
        switch self {
        case .icon: "icon"
        case .total: "total"
        case .site(let key): "site:" + key.storageKey
        }
    }

    init?(stored: String) {
        switch stored {
        case "icon": self = .icon
        case "total": self = .total
        default:
            guard stored.hasPrefix("site:"), let key = SiteKey(storageKey: String(stored.dropFirst(5))) else { return nil }
            self = .site(key)
        }
    }
}

extension AppModel {
    /// The pinned site, if one is.
    var pinnedSite: SiteKey? {
        if case .site(let key) = menuBarDisplay { key } else { nil }
    }

    /// The number beside the menu bar icon and what it means, or nil for the icon alone.
    var menuBarNumber: (value: Int, description: String)? {
        let when = period == .today ? "today" : "in the last \(period.title)"
        switch menuBarDisplay {
        case .icon:
            return nil
        case .total:
            return totals.visitors.map { ($0, "\($0.formatted(.number)) total visitors \(when), across every site") }
        case .site(let key):
            guard let site = allSites.first(where: { $0.connection.id == key.connection && $0.site.id == key.site })?.site,
                  let visitors = summary(key).visitors else { return nil }
            return (visitors, "\(site.name): \(visitors.formatted(.number)) visitors \(when)")
        }
    }
}
