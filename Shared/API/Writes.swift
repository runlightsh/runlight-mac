import Foundation

/// A goal as the API takes it, whole, for adding or changing one.
struct GoalInput: Encodable, Equatable, Sendable {
    var name = ""
    /// `event`, `page`, or `click`.
    var kind = "event"
    var match = ""
    /// For a click goal: `selector` or `link`.
    var clickBy: String?
    /// `none`, `fixed`, or `prop`.
    var valueMode = "none"
    var value: Double?
    var valueProp: String?
    var currency = "USD"

    init() {}

    init(_ goal: Goal) {
        name = goal.name
        kind = switch goal.kind {
        case .event: "event"
        case .page: "page"
        case .click: "click"
        case .other(let raw): raw
        }
        match = goal.match
        clickBy = goal.clickBy
        valueMode = goal.valueMode ?? "none"
        value = goal.value
        valueProp = goal.valueProp
        currency = goal.currency ?? "USD"
    }
}

/// A funnel as the API takes it: a name and two to eight steps.
struct FunnelInput: Encodable, Equatable, Sendable {
    struct Step: Encodable, Equatable, Sendable, Identifiable {
        var id = UUID()
        /// `page` or `event`.
        var kind = "page"
        var match = ""

        private enum CodingKeys: String, CodingKey { case kind, match }
    }

    var name = ""
    var steps: [Step] = [Step(), Step()]

    init() {}

    init(_ funnel: FunnelsResponse.Funnel) {
        name = funnel.name
        steps = funnel.steps.map { Step(kind: $0.kind, match: $0.match) }
    }
}

/// A short link as the API takes it. An empty slug asks for a random one, and an empty domain means the
/// install's own link path.
struct LinkInput: Encodable, Equatable, Sendable {
    var url = ""
    var name = ""
    var slug = ""
    var domain = ""

    init() {}

    init(_ link: ShortLink) {
        url = link.url
        name = link.name
        slug = link.slug
        domain = link.domain
    }

    private enum CodingKeys: String, CodingKey { case url, name, slug, domain }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(url.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .url)
        try container.encode(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .name)
        let slug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        if !slug.isEmpty { try container.encode(slug, forKey: .slug) }
        try container.encode(domain, forKey: .domain)
    }
}

extension RunlightClient {
    func write(_ method: String, _ path: String, site: String?, _ body: some Encodable) async throws(RunlightError) {
        try await change(Request(method: method, path: path, query: site.map { ["site": $0] } ?? [:], body: try Self.json(body)))
    }

    /// Sends a change and reads what the install answers.
    func written<T: Decodable>(_ method: String, _ path: String, site: String?, _ body: some Encodable) async throws(RunlightError) -> T {
        try await Self.send(Request(method: method, path: path, query: site.map { ["site": $0] } ?? [:], body: try Self.json(body)), baseURL: baseURL, token: token, session: session)
    }

    func remove(_ path: String, site: String?, _ body: (some Encodable)? = Optional<[String: String]>.none) async throws(RunlightError) {
        try await change(Request(method: "DELETE", path: path, query: site.map { ["site": $0] } ?? [:], body: try body.map { body throws(RunlightError) in try Self.json(body) }))
    }

    static func json(_ body: some Encodable) throws(RunlightError) -> Data {
        do { return try JSONEncoder().encode(body) } catch { throw .decoding(String(describing: error)) }
    }

    func saveGoal(site: String, id: String?, _ input: GoalInput) async throws(RunlightError) {
        if let id { try await write("PATCH", "/api/goals/\(Self.escape(id))", site: site, input) } else { try await write("POST", "/api/goals", site: site, input) }
    }

    func deleteGoal(site: String, id: String) async throws(RunlightError) {
        try await remove("/api/goals/\(Self.escape(id))", site: site)
    }

    func saveFunnel(site: String, id: String?, _ input: FunnelInput) async throws(RunlightError) {
        if let id { try await write("PATCH", "/api/funnels/\(Self.escape(id))", site: site, input) } else { try await write("POST", "/api/funnels", site: site, input) }
    }

    func deleteFunnel(site: String, id: String) async throws(RunlightError) {
        try await remove("/api/funnels/\(Self.escape(id))", site: site)
    }

    func saveLink(site: String, id: String?, _ input: LinkInput) async throws(RunlightError) {
        if let id { try await write("PATCH", "/api/links/\(Self.escape(id))", site: site, input) } else { try await write("POST", "/api/links", site: site, input) }
    }

    func deleteLink(site: String, id: String) async throws(RunlightError) {
        try await remove("/api/links/\(Self.escape(id))", site: site)
    }
}
