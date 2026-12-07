import Foundation
import WidgetKit

// MARK: The numbers

/// One site's numbers today, fresh from its install or the last the app saw, and when they're from.
struct SiteNumbers: Sendable {
    let site: WidgetShelf.Site
    let visitors: Int?
    let change: Double?
    let sparkline: [Double]
    let slots: Int
    let live: Int?
    let icon: Data?
    let at: Date?
}

struct SitesEntry: TimelineEntry {
    let date: Date
    let sites: [SiteNumbers]
    /// True when nothing is connected in the app yet.
    let empty: Bool
}

enum Fetch {
    /// Today's numbers for these sites, fetched with the tokens the app keeps in the shared Keychain group, or the
    /// app's last ones for a site that can't be reached.
    static func numbers(_ sites: [WidgetShelf.Site], shelf: WidgetShelf, live: Bool) async -> [SiteNumbers] {
        let vault = Keychain(accessGroup: WidgetShelf.keychainGroup)
        let installs = Dictionary(uniqueKeysWithValues: shelf.installs.map { ($0.id, $0) })
        return await withTaskGroup(of: (Int, SiteNumbers).self) { group in
            for (index, site) in sites.enumerated() {
                group.addTask {
                    var snapshot = shelf.today[site.id]
                    var liveCount: Int?
                    if let install = installs[site.connection], let token = vault.token(for: VaultAccount.read(site.connection)) {
                        let client = RunlightClient(baseURL: install.baseURL, token: token)
                        async let stats = try? client.stats(site: site.site, period: .today)
                        async let series = try? client.series(site: site.site, period: .today, interval: "hour", compare: "previous")
                        async let realtime = live ? try? client.realtime(site: site.site) : nil
                        let fetched = (await stats, await series)
                        if let found = fetched.0, let points = fetched.1 {
                            var fresh = SiteSnapshot()
                            fresh.stats = found
                            fresh.statsAt = .now
                            fresh.series = points
                            fresh.seriesAt = .now
                            snapshot = fresh
                        }
                        liveCount = await realtime?.visitors
                    }
                    let summary = Numbers.summary(snapshot, period: .today, now: .now)
                    return (index, SiteNumbers(site: site, visitors: summary.visitors, change: summary.change, sparkline: summary.sparkline,
                                               slots: summary.sparklineSlots, live: liveCount, icon: shelf.icons[site.id], at: snapshot?.updatedAt))
                }
            }
            var found: [(Int, SiteNumbers)] = []
            for await item in group { found.append(item) }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    static let placeholder = SitesEntry(date: .now, sites: [
        SiteNumbers(site: .init(connection: UUID(), site: "example.com", name: "Example", timezone: "UTC"), visitors: 1284, change: 0.12,
                    sparkline: [3, 5, 4, 8, 12, 18, 22, 25, 31, 28, 35, 41, 38], slots: 24, live: 7, icon: nil, at: .now),
    ], empty: false)
}
