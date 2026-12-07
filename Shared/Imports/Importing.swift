import Foundation

/// One import of daily totals, under review until kept.
struct ImportSummary: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let source: String
    /// `review` or `kept`.
    let state: String
    var createdAt: Date?
    var keptAt: Date?
    let from: String
    let to: String
    let days: Int
    let visitors: Int
    let visits: Int
    let pageviews: Int
}

struct ImportMonth: Codable, Equatable, Sendable {
    let month: String
    let visitors: Int
    let visits: Int
    let pageviews: Int
}

/// One step of bringing links across from another service.
struct LinkImportStep: Codable, Sendable {
    struct Failure: Codable, Sendable {
        let slug: String
        let reason: String
    }

    let cursor: String?
    let done: Int
    var total: Int?
    let links: Int
    let clicks: Int
    let skipped: Int
    let failed: [Failure]
}

/// One step of bringing visits across from Umami.
struct UmamiVisitsStep: Codable, Sendable {
    let cursor: String?
    let done: Int
    let total: Int
    let pageviews: Int
    let events: Int
    let visits: Int
}

struct CSVVisitsStep: Codable, Sendable {
    let pageviews: Int
    let events: Int
    let visits: Int
    let skipped: Int
    /// The key the install gave this file's visitors, sent back with each later batch.
    var secret: String?
}

/// CSV visits files, as Runlight's csvvisits.ts reads them: Umami's export or Runlight's own format, sent oldest
/// first in batches of up to 2,000 rows that never split one moment.
enum CSVVisits {
    enum Format: String, Sendable { case umami, runlight }

    static let batch = 2000
    /// The earliest time a row may have, the start of 2000, so a date written 20240501 isn't read as 1970.
    static let earliest = Date(timeIntervalSince1970: 946_684_800)

    static func format(_ columns: [String]) -> Format? {
        let has = Set(columns)
        if has.contains("created_at") && has.contains("url_path") { return .umami }
        if has.contains("time") && (has.contains("path") || has.contains("url")) { return .runlight }
        return nil
    }

    /// A row's time: ISO 8601 with or without a zone, "2024-05-01 12:34:56" (read as UTC without one, as Umami
    /// writes it), or a Unix time in seconds or milliseconds. Nil for anything else, or before 2000.
    static func time(_ row: [String: String], _ format: Format) -> Date? {
        let text = (format == .umami ? row["created_at"] : row["time"])?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !text.isEmpty else { return nil }
        var date: Date?
        if text.wholeMatch(of: /\d+(\.\d+)?/) != nil, let number = Double(text) {
            date = Date(timeIntervalSince1970: number < 1e12 ? (number * 1000).rounded() / 1000 : number.rounded() / 1000)
        } else {
            var iso = text.replacingOccurrences(of: " ", with: "T", options: [], range: text.range(of: " "))
            if iso.firstMatch(of: /[zZ]|[+-]\d\d:?\d\d$/) == nil, iso.contains("T") { iso += "Z" }
            if let match = iso.wholeMatch(of: /(.+[+-]\d\d)(\d\d)/) { iso = "\(match.output.1):\(match.output.2)" }
            for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime], [.withFullDate]] {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = options
                formatter.timeZone = TimeZone(identifier: "UTC")
                if let found = formatter.date(from: iso) { date = found; break }
            }
            if date == nil, iso.wholeMatch(of: /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}Z/) != nil {
                date = ISO8601DateFormatter().date(from: iso.replacingOccurrences(of: "Z", with: ":00Z"))
            }
        }
        guard let date, date >= earliest else { return nil }
        return date
    }

    /// The rows oldest first in batches, or nil when more rows share one moment than a batch holds.
    static func batches(_ rows: [[String: String]], _ format: Format) -> [[[String: String]]]? {
        let timed = rows.compactMap { row in time(row, format).map { (row, $0) } }.enumerated().sorted { a, b in
            a.element.1 == b.element.1 ? a.offset < b.offset : a.element.1 < b.element.1
        }.map(\.element)
        var out: [[[String: String]]] = []
        var index = 0
        while index < timed.count {
            var end = min(index + batch, timed.count)
            // Back up to the start of a moment that would otherwise be split.
            while end < timed.count, end > index, timed[end].1 == timed[end - 1].1 { end -= 1 }
            if end == index { return nil }
            out.append(timed[index..<end].map(\.0))
            index = end
        }
        return out
    }
}

extension RunlightClient {
    func imports(site: String) async throws(RunlightError) -> [ImportSummary] {
        struct Answer: Decodable { let imports: [ImportSummary] }
        let answer: Answer = try await get("/api/imports", ["site": site])
        return answer.imports
    }

    func importDetail(site: String, id: String) async throws(RunlightError) -> (summary: ImportSummary, months: [ImportMonth]) {
        struct Answer: Decodable {
            let `import`: ImportSummary
            let months: [ImportMonth]
        }
        let answer: Answer = try await get("/api/imports/\(Self.escape(id))", ["site": site])
        return (answer.import, answer.months)
    }

    /// Starts an import of daily totals, which discards any of the site's imports still under review.
    func startImport(site: String, source: String) async throws(RunlightError) -> ImportSummary {
        struct Answer: Decodable { let `import`: ImportSummary }
        let answer: Answer = try await written("POST", "/api/imports", site: site, ["source": source])
        return answer.import
    }

    /// Sends a batch of whole days. Days the site already has visits for, or that fall outside what it keeps, are
    /// skipped, and the answer counts both.
    @discardableResult
    func importRows(site: String, id: String, rows: [ImportedRow]) async throws(RunlightError) -> (added: Int, skipped: Int) {
        struct Body: Encodable { let rows: [ImportedRow] }
        struct Answer: Decodable {
            let addedDays: Int
            let skippedDays: Int
        }
        let answer: Answer = try await written("POST", "/api/imports/\(Self.escape(id))/rows", site: site, Body(rows: rows))
        return (answer.addedDays, answer.skippedDays)
    }

    func keepImport(site: String, id: String) async throws(RunlightError) {
        try await write("POST", "/api/imports/\(Self.escape(id))/keep", site: site, [String: String]())
    }

    func deleteImport(site: String, id: String) async throws(RunlightError) {
        try await remove("/api/imports/\(Self.escape(id))", site: site)
    }

    func umamiWebsites(credentials: [String: String]) async throws(RunlightError) -> [(id: String, name: String, domain: String)] {
        struct Website: Decodable {
            let id: String
            let name: String
            let domain: String
        }
        struct Body: Encodable { let credentials: [String: String] }
        struct Answer: Decodable { let websites: [Website] }
        let answer: Answer = try await written("POST", "/api/import/umami/websites", site: nil, Body(credentials: credentials))
        return answer.websites.map { ($0.id, $0.name, $0.domain) }
    }

    func importUmamiVisits(site: String, credentials: [String: String], website: String, cursor: String?) async throws(RunlightError) -> UmamiVisitsStep {
        struct Body: Encodable {
            let credentials: [String: String]
            let website: String
            let cursor: String?
        }
        return try await written("POST", "/api/import/umami/visits", site: site, Body(credentials: credentials, website: website, cursor: cursor))
    }

    func importCSVVisits(site: String, rows: [[String: String]], secret: String?) async throws(RunlightError) -> CSVVisitsStep {
        struct Body: Encodable {
            let rows: [[String: String]]
            var secret: String?
        }
        return try await written("POST", "/api/import/csv/visits", site: site, Body(rows: rows, secret: secret))
    }

    func importLinksStep(site: String, source: String, credentials: [String: String], cursor: String?, done: Int) async throws(RunlightError) -> LinkImportStep {
        struct Body: Encodable {
            let credentials: [String: String]
            let cursor: String?
            let done: Int
        }
        return try await written("POST", "/api/links/import/\(Self.escape(source))", site: site, Body(credentials: credentials, cursor: cursor, done: done))
    }

    /// Adds many short links at once from rows with `url` and, if they have them, `slug`, `name`, and `domain`.
    func importLinks(site: String, rows: [[String: String]]) async throws(RunlightError) -> (created: Int, failed: [(row: Int, reason: String)]) {
        struct Body: Encodable { let rows: [[String: String]] }
        struct Failure: Decodable {
            let row: Int
            let reason: String
        }
        struct Answer: Decodable {
            let created: Int
            let failed: [Failure]
        }
        let answer: Answer = try await written("POST", "/api/links/import", site: site, Body(rows: rows))
        return (answer.created, answer.failed.map { ($0.row, $0.reason) })
    }
}
