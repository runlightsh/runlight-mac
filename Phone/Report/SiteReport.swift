import Foundation
import Observation
import SwiftUI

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

    /// The metric's colour on its card and in the chart, fixed whatever else is charted. As on the dashboard, Visit
    /// duration takes the violet (its seventh slot), since the green sat too close to Pageviews.
    var color: Color {
        switch self {
        case .visitors: Dash.series[0]
        case .visits: Dash.series[1]
        case .pageviews: Dash.series[2]
        case .viewsPerVisit: Dash.series[3]
        case .bounceRate: Dash.series[4]
        case .visitDuration: Dash.series[6]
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
    /// The numbers the chart shows, in the cards' order. Tapping a card adds or removes it, as on the dashboard;
    /// the last one stays.
    private(set) var charted: [ReportMetric] = [.visitors]

    func toggle(_ metric: ReportMetric) {
        if charted.contains(metric) {
            if charted.count > 1 { charted.removeAll { $0 == metric } }
        } else {
            charted = ReportMetric.allCases.filter { charted.contains($0) || $0 == metric }
        }
    }

    private(set) var stats: StatsResponse?
    private(set) var series: SeriesResponse?
    private(set) var rows: [String: [BreakdownRow]] = [:]
    /// Why a box's rows could not be fetched, so it can say so and offer to try again instead of spinning.
    private(set) var rowFailures: [String: RunlightError] = [:]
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
    /// The dimensions being fetched on their own right now, so a box scrolled away and back doesn't ask twice.
    private var fetching: Set<String> = []

    /// Whether this connection may add and change goals, funnels, and links.
    let canEdit: Bool

    init(key: SiteKey, client: RunlightClient, query: ReportQuery, canEdit: Bool = false) {
        self.key = key
        self.client = client
        self.query = query
        self.canEdit = canEdit
        #if DEBUG
        // `-Chart visitors,bounceRate` charts those numbers from the start, for the Simulator.
        if let named = UserDefaults.standard.string(forKey: "Chart") {
            let metrics = named.split(separator: ",").compactMap { ReportMetric(rawValue: String($0)) }
            if !metrics.isEmpty { charted = ReportMetric.allCases.filter(metrics.contains) }
        }
        // `-Filters "page:is:/pricing;country:is:US"` starts with those filters, for the Simulator.
        if let named = UserDefaults.standard.string(forKey: "Filters") {
            self.query.filters = named.split(separator: ";").compactMap { item in
                let parts = item.split(separator: ":", maxSplits: 2).map(String.init)
                return parts.count == 3 ? ReportFilter(dimension: parts[0], op: parts[1], value: parts[2]) : nil
            }
        }
        #endif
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
        rows = results.7.compactMapValues { try? $0.get() }
        rowFailures = results.7.compactMapValues { result in
            if case .failure(let error) = result { error } else { nil }
        }
        loading = false
        // Boxes opened while this load ran asked under the same turn, and the lines above dropped their rows.
        for dimension in wanted.subtracting(dimensions) {
            fetchAlone(dimension)
        }
    }

    /// The rows a box's tab shows, fetched the first time the tab is opened.
    func rows(for dimension: String) -> [BreakdownRow]? { rows[dimension] }

    /// Asks for a box's rows unless they are here or on their way. The fetch belongs to the report rather than the
    /// box, so scrolling the box out of sight (which ends its task) can't leave it spinning with nothing coming.
    func want(_ dimension: String) {
        wanted.insert(dimension)
        guard rows[dimension] == nil, !fetching.contains(dimension) else { return }
        fetchAlone(dimension)
    }

    private func fetchAlone(_ dimension: String) {
        fetching.insert(dimension)
        rowFailures[dimension] = nil
        let turn = generation
        Task {
            defer { fetching.remove(dimension) }
            let result = await Self.attempt { [client, key, query] in try await client.breakdown(site: key.site, query: query, dimension: dimension) }
            guard turn == generation else { return }
            switch result {
            case .success(let found): rows[dimension] = found.rows
            case .failure(let error): rowFailures[dimension] = error
            }
        }
    }

    /// Values seen for a dimension in this range, for the filter form to offer, leaving out any filter already on
    /// that dimension (as the dashboard does), so the other values still show.
    func suggestions(for dimension: String) async throws(RunlightError) -> [BreakdownRow] {
        var scoped = query
        let filtered = dimension == "entry" || dimension == "exit" ? "page" : dimension
        scoped.filters.removeAll { $0.dimension == filtered }
        scoped.compare = "off"
        return try await client.breakdown(site: key.site, query: scoped, dimension: dimension, limit: 50).rows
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

    func clearFilters() {
        query.filters.removeAll()
    }

    private nonisolated static func attempt<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, RunlightError> {
        do { return .success(try await work()) } catch { return .failure(error as? RunlightError ?? .unreachable(error.localizedDescription)) }
    }

    private static func breakdowns(_ client: RunlightClient, site: String, query: ReportQuery, dimensions: Set<String>) async -> [String: Result<[BreakdownRow], RunlightError>] {
        await withTaskGroup(of: (String, Result<[BreakdownRow], RunlightError>).self) { group in
            for dimension in dimensions {
                group.addTask { (dimension, await attempt { try await client.breakdown(site: site, query: query, dimension: dimension).rows }) }
            }
            var found: [String: Result<[BreakdownRow], RunlightError>] = [:]
            for await (dimension, result) in group { found[dimension] = result }
            return found
        }
    }
}
