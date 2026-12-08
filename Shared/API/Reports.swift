import Foundation

/// A filter on a report: `dimension:op:value`, where op is `is`, `not`, or `contains`.
struct ReportFilter: Hashable, Codable, Sendable, Identifiable {
    var dimension: String
    var op: String = "is"
    var value: String

    var id: String { encoded }
    var encoded: String { "\(dimension):\(op):\(value)" }
}

/// What a report covers: a period or a range of dates, what it is compared with, and its filters. The dashboard
/// and the API name periods the same way, so a report here reads exactly as the dashboard's does.
struct ReportQuery: Hashable, Codable, Sendable {
    enum Span: Hashable, Codable, Sendable {
        case period(String)
        /// Both dates inclusive, as YYYY-MM-DD.
        case dates(from: String, to: String)
    }

    var span: Span = .period("today")
    /// `previous`, `year`, or `off`.
    var compare: String = "previous"
    var filters: [ReportFilter] = []

    /// Every period the API offers, in the dashboard's order, with what the app calls it.
    static let periods: [(id: String, title: String)] = [
        ("today", "Today"), ("yesterday", "Yesterday"), ("7d", "Last 7 days"), ("30d", "Last 30 days"), ("90d", "Last 90 days"),
        ("month", "This month"), ("last_month", "Last month"), ("year", "This year"), ("12mo", "Last 12 months"), ("all", "All time"),
    ]

    var title: String {
        switch span {
        case .period(let id): Self.periods.first { $0.id == id }?.title ?? id
        case .dates(let from, let to): from == to ? from : "\(from) to \(to)"
        }
    }

    /// Whether the report covers a single day, so its chart counts by the hour.
    var isOneDay: Bool {
        switch span {
        case .period(let id): id == "today" || id == "yesterday"
        case .dates(let from, let to): from == to
        }
    }

    var parameters: [String: String] {
        var items = ["compare": compare]
        switch span {
        case .period(let id): items["period"] = id
        case .dates(let from, let to):
            items["from"] = from
            items["to"] = to
        }
        return items
    }

    var filterItems: [URLQueryItem] { filters.map { URLQueryItem(name: "filter", value: $0.encoded) } }
}

/// `GET /api/rhythm`: visits by weekday (Monday first) and hour.
struct RhythmResponse: Codable, Equatable, Sendable {
    let grid: [[Int]]
}

/// `GET /api/vitals`: Core Web Vitals for the range, when the site measures them.
struct VitalsResponse: Codable, Equatable, Sendable {
    struct Passed: Codable, Equatable, Sendable {
        let measured: Int
        let passed: Int
        var share: Double? { measured > 0 ? Double(passed) / Double(measured) : nil }
    }

    struct Metric: Codable, Equatable, Sendable {
        struct Bin: Codable, Equatable, Sendable {
            var to: Double?
            let n: Int
        }

        struct Series: Codable, Equatable, Sendable {
            var p50: [Double?]
            var p75: [Double?]
            var p90: [Double?]
        }

        let n: Int
        var p50: Double?
        var p75: Double?
        var p90: Double?
        var good: Double?
        var improve: Double?
        var poor: Double?
        var bins: [Bin]?
        var series: Series?
        var previous: Double?
    }

    /// A page or a country with its page loads and the p75 of each vital.
    struct Row: Codable, Equatable, Sendable {
        var path: String?
        var country: String?
        let loads: Int
        var lcp: Double?
        var inp: Double?
        var cls: Double?
        var fcp: Double?
        var ttfb: Double?
    }

    let measuring: Bool
    var loads: Int?
    var passed: Passed?
    var previousPassed: Passed?
    var metrics: [String: Metric]?
    var pages: [Row]?
    var countries: [Row]?
    var starts: [Double]?
}

/// `GET /api/funnels`: each funnel with how many visits reached each step.
struct FunnelsResponse: Codable, Equatable, Sendable {
    struct Funnel: Codable, Equatable, Sendable, Identifiable {
        struct Step: Codable, Equatable, Sendable {
            let kind: String
            let match: String
            var visits: Int?
        }

        let id: String
        let name: String
        let steps: [Step]
    }

    let funnels: [Funnel]
}

/// `GET /api/event-props`: an event's property names, and the values of one of them.
struct EventPropsResponse: Codable, Equatable, Sendable {
    struct Key: Codable, Equatable, Sendable {
        let key: String
        let events: Int
    }

    struct Row: Codable, Equatable, Sendable {
        let value: String
        let events: Int
        var visitors: Int?
    }

    let keys: [Key]
    var key: String?
    let rows: [Row]
}

/// A city where people are now, from `GET /api/realtime?cities=1`.
struct RealtimeCity: Codable, Equatable, Sendable {
    let country: String
    var region: String?
    let city: String
    let visitors: Int
}

extension RunlightClient {
    /// A report for a site over a query, with any other parameters the report takes.
    func report<T: Decodable>(_ path: String, site: String, query: ReportQuery, _ extra: [String: String] = [:]) async throws(RunlightError) -> T {
        var parameters = query.parameters
        parameters["site"] = site
        for (key, value) in extra { parameters[key] = value }
        return try await Self.send(Request(method: "GET", path: path, query: parameters, repeated: query.filterItems), baseURL: baseURL, token: token, session: session)
    }

    func stats(site: String, query: ReportQuery) async throws(RunlightError) -> StatsResponse {
        try await report("/api/stats", site: site, query: query)
    }

    /// The range's points, by the hour for one day and by the day otherwise, unless an interval is given.
    func series(site: String, query: ReportQuery, interval: String? = nil) async throws(RunlightError) -> SeriesResponse {
        try await report("/api/series", site: site, query: query, ["interval": interval ?? (query.isOneDay ? "hour" : "day")])
    }

    func breakdown(site: String, query: ReportQuery, dimension: String, limit: Int = 10, page: Int = 1) async throws(RunlightError) -> BreakdownResponse {
        try await report("/api/breakdown", site: site, query: query, ["dimension": dimension, "limit": String(limit), "page": String(page)])
    }

    func rhythm(site: String, query: ReportQuery) async throws(RunlightError) -> RhythmResponse {
        try await report("/api/rhythm", site: site, query: query)
    }

    func vitals(site: String, query: ReportQuery) async throws(RunlightError) -> VitalsResponse {
        try await report("/api/vitals", site: site, query: query)
    }

    func goals(site: String, query: ReportQuery) async throws(RunlightError) -> GoalsResponse {
        try await report("/api/goals", site: site, query: query)
    }

    func funnels(site: String, query: ReportQuery) async throws(RunlightError) -> FunnelsResponse {
        try await report("/api/funnels", site: site, query: query)
    }

    func links(site: String, query: ReportQuery) async throws(RunlightError) -> LinksResponse {
        try await report("/api/links", site: site, query: query)
    }

    func eventProps(site: String, query: ReportQuery, event: String, key: String? = nil) async throws(RunlightError) -> EventPropsResponse {
        try await report("/api/event-props", site: site, query: query, ["event": event].merging(key.map { ["key": $0] } ?? [:]) { a, _ in a })
    }

    /// Who is on the site now, with the cities they are in.
    func realtimeWithCities(site: String) async throws(RunlightError) -> Realtime {
        try await get("/api/realtime", ["site": site, "cities": "1"])
    }
}

/// `GET /api/journeys`: the top pages at each step of a visit, how many went no further, and the commonest paths.
struct JourneysResponse: Codable, Equatable, Sendable {
    struct Column: Codable, Equatable, Sendable {
        struct Item: Codable, Equatable, Sendable {
            let value: String
            let visits: Int
        }

        let items: [Item]
        let visits: Int
        var left: Int?
    }

    struct JourneyPath: Codable, Equatable, Sendable {
        let pages: [String]
        let visits: Int
    }

    let visits: Int
    let columns: [Column]
    let paths: [JourneyPath]
    var sampled: Int?
}

extension RunlightClient {
    /// `through` follows one page at one step, as `step:page`, the step counted from 0.
    func journeys(site: String, query: ReportQuery, steps: Int, start: String?, end: String?, through: String?) async throws(RunlightError) -> JourneysResponse {
        var extra = ["steps": String(steps)]
        if let start { extra["start"] = start }
        if let end { extra["end"] = end }
        if let through { extra["through"] = through }
        return try await report("/api/journeys", site: site, query: query, extra)
    }
}

/// `GET /api/goals/:id`: one goal's conversions over the range, and by channel, source, and page.
struct GoalDetail: Codable, Sendable {
    struct Totals: Codable, Sendable {
        let conversions: Int
        let visitors: Int
        var revenue: Double?
        let rate: Double
    }

    struct Point: Codable, Sendable {
        let start: Date
        let conversions: Int
        var revenue: Double?
    }

    struct Row: Codable, Sendable {
        let value: String
        let conversions: Int
        var visitors: Int?
        var revenue: Double?
    }

    let goal: Goal
    var range: ReportRange?
    let totals: Totals
    let series: [Point]
    var channels: [Row]?
    var sources: [Row]?
    var pages: [Row]?
}

/// `GET /api/goals/:id/conversions`: a goal's newest conversions, each to the hour it happened in, with where its
/// visit came from. An install older than this answers 404, and the app leaves the list out.
struct ConversionsResponse: Codable, Sendable {
    struct Conversion: Codable, Sendable {
        let session: String
        let hour: Date
        let path: String
        var value: Double?
        var source: String?
        var channel: String?
        var country: String?
        var device: String?
    }

    var range: ReportRange?
    let limit: Int
    let conversions: [Conversion]
}

/// `GET /api/goals/:id/conversions/:visit`: the way to one conversion. The visits are the same person's that day,
/// oldest first, the last ending at the conversion; times are milliseconds since the first visit began.
struct ConversionPath: Codable, Sendable {
    struct Step: Codable, Sendable {
        /// "page" or "event".
        let kind: String
        let value: String
        let after: Double
        var conversion: Bool?
        var amount: Double?
    }

    struct Visit: Codable, Sendable {
        let session: String
        let after: Double
        var source: String?
        var channel: String?
        var referrerHost: String?
        var utmCampaign: String?
        var country: String?
        var device: String?
        var browser: String?
        /// Steps left out of the middle of a long visit, and how many come before the gap.
        var skipped: Int?
        var skippedAt: Int?
        let steps: [Step]
    }

    /// The site's local day the visitor id was made for, YYYY-MM-DD: the path reaches back no further.
    let day: String
    let hour: Date
    let limit: Int
    let visits: [Visit]
}

extension RunlightClient {
    func goalDetail(site: String, id: String, query: ReportQuery) async throws(RunlightError) -> GoalDetail {
        try await report("/api/goals/\(Self.escape(id))", site: site, query: query)
    }

    func conversions(site: String, goal: String, query: ReportQuery) async throws(RunlightError) -> ConversionsResponse {
        try await report("/api/goals/\(Self.escape(goal))/conversions", site: site, query: query)
    }

    func conversionPath(site: String, goal: String, visit: String, query: ReportQuery) async throws(RunlightError) -> ConversionPath {
        try await report("/api/goals/\(Self.escape(goal))/conversions/\(Self.escape(visit))", site: site, query: query)
    }

    func linkDetail(site: String, id: String, query: ReportQuery) async throws(RunlightError) -> LinkDetail {
        try await report("/api/links/\(Self.escape(id))", site: site, query: query)
    }

    /// A report's rows as the CSV file the dashboard exports, saved to a temporary file named for it.
    func exportCSV(site: String, query: ReportQuery, dimension: String, name: String) async throws(RunlightError) -> URL {
        var parameters = query.parameters
        parameters["site"] = site
        parameters["dimension"] = dimension
        parameters["format"] = "csv"
        parameters["limit"] = "1000"
        let data = try await raw(Request(method: "GET", path: "/api/breakdown", query: parameters, repeated: query.filterItems))
        let file = FileManager.default.temporaryDirectory.appending(path: "\(name).csv")
        do { try data.write(to: file) } catch { throw .local("The CSV couldn't be saved on this phone.") }
        return file
    }
}
