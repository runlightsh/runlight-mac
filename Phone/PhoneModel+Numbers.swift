import Foundation
import WidgetKit

extension PhoneModel {
    // MARK: What the screens read

    func snapshot(_ key: SiteKey, _ period: Period? = nil) -> SiteSnapshot? {
        snapshots[period ?? self.period]?[key]
    }

    func summary(_ key: SiteKey) -> SiteSummary {
        Numbers.summary(snapshot(key), period: period, now: now())
    }

    /// Visitors across every site, and the change on the same terms as the rows.
    var totals: Numbers.Totals {
        let live = Set(allKeys)
        return Numbers.totals(Array((snapshots[period] ?? [:]).filter { live.contains($0.key) }.values), period: period, now: now())
    }

    /// A connection's sites, the most visitors first, with sites that have no numbers yet last.
    func rankedSites(_ state: ConnectionState) -> [Site] {
        state.sites.enumerated().sorted { a, b in
            let left = snapshot(SiteKey(connection: state.id, site: a.element.id))?.stats?.stats.visitors ?? -1
            let right = snapshot(SiteKey(connection: state.id, site: b.element.id))?.stats?.stats.visitors ?? -1
            return left != right ? left > right : a.offset < b.offset
        }.map(\.element)
    }

    func site(_ key: SiteKey) -> Site? {
        connections.first { $0.id == key.connection }?.sites.first { $0.id == key.site }
    }

    /// When the numbers on screen last changed.
    var updatedAt: Date? {
        (snapshots[period] ?? [:]).values.compactMap(\.updatedAt).max()
    }

    private var allKeys: [SiteKey] {
        connections.flatMap { state in state.sites.map { SiteKey(connection: state.id, site: $0.id) } }
    }

    // MARK: Fetching

    /// The numbers for every site on the period shown, and any icons not asked for in a day. Each
    /// install's sites load a few at a time, so a big install doesn't get every request at once.
    func refreshNumbers() async {
        let period = self.period
        await withTaskGroup(of: Void.self) { group in
            for state in connections where state.status.isOK || state.status == .checking {
                guard let client = client(for: state.id) else { continue }
                let keys = state.sites.map { SiteKey(connection: state.id, site: $0.id) }
                group.addTask {
                    await self.load(keys, period: period, client: client)
                }
            }
        }
        saveNumbers(period)
        if period == .today { shareWithWidgets() }
    }

    /// Leaves the sites, their icons, and today's numbers in the App Group for the widgets, and asks them to redraw.
    func shareWithWidgets() {
        guard sharesWithWidgets else { return }
        widgetShelf().write()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// What the widgets get: the sites in the order the app shows them, their icons, and today's numbers.
    func widgetShelf() -> WidgetShelf {
        var shelf = WidgetShelf()
        shelf.installs = connections.map { WidgetShelf.Install(id: $0.id, name: $0.connection.name, baseURL: $0.connection.baseURL) }
        for state in connections {
            for site in rankedSites(state) {
                let entry = WidgetShelf.Site(connection: state.id, site: site.id, name: site.name, timezone: site.timezone)
                shelf.sites.append(entry)
                if let snapshot = snapshots[.today]?[entry.key] { shelf.today[entry.id] = snapshot }
                if let icon = icons[entry.key]?.data, !icon.isEmpty, icon.count < 60_000 { shelf.icons[entry.id] = icon }
            }
        }
        shelf.savedAt = now()
        return shelf
    }

    private func load(_ keys: [SiteKey], period: Period, client: RunlightClient) async {
        var index = 0
        while index < keys.count {
            let batch = keys[index..<min(index + 4, keys.count)]
            index += 4
            await withTaskGroup(of: Void.self) { group in
                for key in batch {
                    group.addTask { await self.loadSite(key, period: period, client: client) }
                }
            }
        }
    }

    private func loadSite(_ key: SiteKey, period: Period, client: RunlightClient) async {
        do {
            async let stats = client.stats(site: key.site, period: period)
            async let series = client.series(site: key.site, period: period, interval: Numbers.interval(for: period), compare: "previous")
            async let goals = client.goals(site: key.site, period: period)
            let at = now()
            var snapshot = SiteSnapshot()
            snapshot.stats = try await stats
            snapshot.statsAt = at
            snapshot.series = try await series
            snapshot.seriesAt = at
            snapshot.goals = try await goals
            snapshot.goalsAt = at
            snapshots[period, default: [:]][key] = snapshot
            failures[key] = nil
            offline = false
        } catch {
            note(error as? RunlightError ?? .unreachable(error.localizedDescription), for: key)
        }
        if icons[key].map({ now().timeIntervalSince($0.checkedAt) > 86_400 }) ?? true {
            // A site with no icon is remembered as none (an empty Data), so it isn't asked for again on every
            // refresh; `try?` would fold that answer in with a failure.
            do throws(RunlightError) {
                let data = try await client.icon(site: key.site)
                icons[key] = IconEntry(data: data ?? Data(), checkedAt: now())
                saveIcons(key.connection)
            } catch {}
        }
    }

    /// Who's on now, and the top pages and sources for the period shown, for one open site.
    func refreshDetail(_ key: SiteKey) async {
        guard let client = client(for: key.connection) else { return }
        let period = self.period
        do {
            async let realtime = client.realtime(site: key.site)
            async let pages = client.breakdown(site: key.site, period: period, dimension: .page, limit: 8)
            async let sources = client.breakdown(site: key.site, period: period, dimension: .source, limit: 8)
            let live = try await realtime
            let at = now()
            details[key, default: SiteDetail()].realtime = live
            details[key, default: SiteDetail()].realtimeAt = at
            details[key, default: SiteDetail()].breakdowns[period] = SiteDetail.Breakdowns(pages: try await pages.rows, sources: try await sources.rows, at: at)
        } catch {
            note(error as? RunlightError ?? .unreachable(error.localizedDescription), for: key)
        }
    }

    /// Who's on now, alone, for the live count while a site is open.
    func refreshLive(_ key: SiteKey) async {
        guard let client = client(for: key.connection), let live = try? await client.realtime(site: key.site) else { return }
        details[key, default: SiteDetail()].realtime = live
        details[key, default: SiteDetail()].realtimeAt = now()
    }

    /// Sorts a failure into the connection's status, the site's row, or the whole app being offline.
    private func note(_ error: RunlightError, for key: SiteKey) {
        if Task.isCancelled { return }
        if error == .offline {
            offline = true
        } else if error.isTokenRejected {
            update(key.connection) { $0.status = .tokenRejected }
        } else {
            failures[key] = error
        }
    }

    // MARK: Cache

    func loadCache() {
        for state in connections {
            for period in Period.allCases {
                for (site, snapshot) in store.cached([String: SiteSnapshot].self, Self.snapshotsKey(state.id, period)) ?? [:] {
                    snapshots[period, default: [:]][SiteKey(connection: state.id, site: site)] = snapshot
                }
            }
            for (site, icon) in store.cached([String: IconEntry].self, Self.iconsKey(state.id)) ?? [:] {
                icons[SiteKey(connection: state.id, site: site)] = icon
            }
        }
    }

    private func saveNumbers(_ period: Period) {
        for state in connections {
            let entries = (snapshots[period] ?? [:]).filter { $0.key.connection == state.id }
            store.cache(Dictionary(uniqueKeysWithValues: entries.map { ($0.key.site, $0.value) }), Self.snapshotsKey(state.id, period))
        }
    }

    private func saveIcons(_ connection: UUID) {
        let entries = icons.filter { $0.key.connection == connection }
        store.cache(Dictionary(uniqueKeysWithValues: entries.map { ($0.key.site, $0.value) }), Self.iconsKey(connection))
    }

    static func snapshotsKey(_ connection: UUID, _ period: Period) -> String { "\(connection.uuidString)/numbers-\(period.rawValue)" }
    static func iconsKey(_ connection: UUID) -> String { "\(connection.uuidString)/icons" }
}
