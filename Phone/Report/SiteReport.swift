import Foundation
import Observation

/// One of the six numbers the dashboard shows across its top, which the chart follows when tapped.
enum ReportMetric: String, CaseIterable, Identifiable, Sendable {
    case visitors, visits, pageviews, viewsPerVisit, bounceRate, visitDuration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .visitors: "Visitors"
        case .visits: "Visits"
        case .pageviews: "Pageviews"
        case .viewsPerVisit: "Views per visit"
        case .bounceRate: "Bounce rate"
        case .visitDuration: "Visit duration"
        }
    }

    /// Whether a rise is good news. A bounce rate going up is not.
    var risingIsGood: Bool { self != .bounceRate }

    func value(_ stats: Stats) -> Double {
        switch self {
        case .visitors: Double(stats.visitors)
        case .visits: Double(stats.visits)
        case .pageviews: Double(stats.pageviews)
        case .viewsPerVisit: stats.viewsPerVisit
        case .bounceRate: stats.bounceRate
        case .visitDuration: stats.visitDuration
        }
    }

    func value(_ point: SeriesPoint) -> Double? {
        switch self {
        case .visitors: Double(point.visitors)
        case .visits: Double(point.visits)
        case .pageviews: Double(point.pageviews)
        case .viewsPerVisit: point.viewsPerVisit
        case .bounceRate: point.bounceRate
        case .visitDuration: point.visitDuration
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .visitors, .visits, .pageviews: NumberText.compact(Int(value.rounded()))
        case .viewsPerVisit: value.formatted(.number.precision(.fractionLength(1)))
        case .bounceRate: NumberText.share(value)
        case .visitDuration: NumberText.duration(value)
        }
    }
}

/// Everything one site's screen shows, for the query it is set to. Each box's tab fetches its own rows, and a
/// newer query wins over answers still on their way for an older one.
@MainActor
@Observable
final class SiteReport {
    let key: SiteKey
    /// The install's client, for the settings screens.
    let client: RunlightClient

    var query: ReportQuery {
        didSet { if query != oldValue { Task { await load() } } }
    }
    /// The number the chart shows.
    var metric: ReportMetric = .visitors

    private(set) var stats: StatsResponse?
    private(set) var series: SeriesResponse?
    private(set) var rows: [String: [BreakdownRow]] = [:]
    private(set) var rhythm: RhythmResponse?
    private(set) var vitals: VitalsResponse?
    private(set) var goals: GoalsResponse?
    private(set) var funnels: FunnelsResponse?
    private(set) var links: LinksResponse?
    private(set) var realtime: Realtime?
    private(set) var failure: RunlightError?
    private(set) var loading = false

    /// Counts loads, so an answer for an earlier query is thrown away rather than shown under a newer one.
    private var generation = 0
    /// The dimensions the boxes are showing, fetched again whenever the query changes.
    private var wanted: Set<String> = []

    /// Whether this connection may add and change goals, funnels, and links.
    let canEdit: Bool

    init(key: SiteKey, client: RunlightClient, query: ReportQuery, canEdit: Bool = false) {
        self.key = key
        self.client = client
        self.query = query
        self.canEdit = canEdit
    }

    // MARK: Changes. Each reloads the screen once the install has it.

    func saveGoal(id: String?, _ input: GoalInput) async throws(RunlightError) {
        try await client.saveGoal(site: key.site, id: id, input)
        await load()
    }

    func deleteGoal(id: String) async throws(RunlightError) {
        try await client.deleteGoal(site: key.site, id: id)
        await load()
    }

    func saveFunnel(id: String?, _ input: FunnelInput) async throws(RunlightError) {
        try await client.saveFunnel(site: key.site, id: id, input)
        await load()
    }

    func deleteFunnel(id: String) async throws(RunlightError) {
        try await client.deleteFunnel(site: key.site, id: id)
        await load()
    }

    func saveLink(id: String?, _ input: LinkInput) async throws(RunlightError) {
        try await client.saveLink(site: key.site, id: id, input)
        await load()
    }

    func deleteLink(id: String) async throws(RunlightError) {
        try await client.deleteLink(site: key.site, id: id)
        await load()
    }

    /// Fetches every report for the query, side by side.
    func load() async {
        generation += 1
        let turn = generation
        let query = self.query
        let site = key.site
        let client = self.client
        loading = true
        failure = nil
        let dimensions = wanted
        async let stats = Self.attempt { try await client.stats(site: site, query: query) }
        async let series = Self.attempt { try await client.series(site: site, query: query) }
        async let rhythm = Self.attempt { try await client.rhythm(site: site, query: query) }
        async let vitals = Self.attempt { try await client.vitals(site: site, query: query) }
        async let goals = Self.attempt { try await client.goals(site: site, query: query) }
        async let funnels = Self.attempt { try await client.funnels(site: site, query: query) }
        async let links = Self.attempt { try await client.links(site: site, query: query) }
        async let breakdowns = Self.breakdowns(client, site: site, query: query, dimensions: dimensions)
        let results = await (stats, series, rhythm, vitals, goals, funnels, links, breakdowns)
        guard turn == generation else { return }
        if case .failure(let error) = results.0 { failure = error }
        self.stats = try? results.0.get()
        self.series = try? results.1.get()
        self.rhythm = try? results.2.get()
        self.vitals = try? results.3.get()
        self.goals = try? results.4.get()
        self.funnels = try? results.5.get()
        self.links = try? results.6.get()
        rows = results.7
        loading = false
        // Boxes opened while this load ran asked under the same turn, and the line above dropped their rows.
        for dimension in wanted.subtracting(dimensions) {
            Task { await fetch(dimension) }
        }
    }

    /// The rows a box's tab shows, fetched the first time the tab is opened.
    func rows(for dimension: String) -> [BreakdownRow]? { rows[dimension] }

    func want(_ dimension: String) async {
        guard !wanted.contains(dimension) else { return }
        wanted.insert(dimension)
        await fetch(dimension)
    }

    private func fetch(_ dimension: String) async {
        let turn = generation
        let found = try? await client.breakdown(site: key.site, query: query, dimension: dimension)
        guard turn == generation, let found else { return }
        rows[dimension] = found.rows
    }

    /// A longer list for one dimension, a page at a time, for the screen behind Show more.
    func more(_ dimension: String, page: Int) async throws(RunlightError) -> [BreakdownRow] {
        try await client.breakdown(site: key.site, query: query, dimension: dimension, limit: 100, page: page).rows
    }

    func journeys(steps: Int, start: String?, end: String?, through: String?) async throws(RunlightError) -> JourneysResponse {
        try await client.journeys(site: key.site, query: query, steps: steps, start: start, end: end, through: through)
    }

    func eventProps(_ event: String, key: String? = nil) async throws(RunlightError) -> EventPropsResponse {
        try await client.eventProps(site: self.key.site, query: query, event: event, key: key)
    }

    /// Who is on the site now, every 15 seconds while the screen is open.
    func refreshLive() async {
        if let live = try? await client.realtimeWithCities(site: key.site) { realtime = live }
    }

    func addFilter(_ filter: ReportFilter) {
        guard !query.filters.contains(filter) else { return }
        query.filters.append(filter)
    }

    func removeFilter(_ filter: ReportFilter) {
        query.filters.removeAll { $0 == filter }
    }

    private nonisolated static func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, RunlightError> {
        do { return .success(try await work()) } catch { return .failure(error as? RunlightError ?? .unreachable(error.localizedDescription)) }
    }

    private static func breakdowns(_ client: RunlightClient, site: String, query: ReportQuery, dimensions: Set<String>) async -> [String: [BreakdownRow]] {
        await withTaskGroup(of: (String, [BreakdownRow]?).self) { group in
            for dimension in dimensions {
                group.addTask { (dimension, try? await client.breakdown(site: site, query: query, dimension: dimension).rows) }
            }
            var found: [String: [BreakdownRow]] = [:]
            for await (dimension, rows) in group { if let rows { found[dimension] = rows } }
            return found
        }
    }
}
