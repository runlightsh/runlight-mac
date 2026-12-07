import Foundation

/// A day's totals for one value of one report, in the shape Runlight keeps a built day: dim "" holds the day's
/// totals, and the others hold a value each, as the dashboard's plausible.ts makes them.
struct ImportedRow: Codable, Equatable, Hashable, Sendable {
    var day: String
    var dim: String
    var value: String
    var visitors = 0
    var visits = 0
    var pageviews = 0
    var bounced = 0
    /// Milliseconds, added up over the visits.
    var duration = 0
    /// For pages: milliseconds read, over the pageviews that reported it.
    var engaged = 0
    var views = 0
    var scrollSum = 0
    var scrollN = 0
    var events = 0
}

/// What a Plausible export holds, read and turned into Runlight's daily totals.
struct PlausibleExport: Sendable {
    var rows: [ImportedRow]
    var tables: [String]
    var from: String
    var to: String
    var days: Int

    private static let browsers = [
        "Microsoft Edge": "Edge", "Mobile Safari": "Safari", "Chrome Mobile": "Chrome", "Chrome Mobile iOS": "Chrome",
        "Chrome Webview": "Android WebView", "Firefox Mobile": "Firefox", "Firefox iOS": "Firefox", "Opera Mobile": "Opera",
        "Samsung Browser": "Samsung Internet", "Yandex": "Yandex Browser", "DuckDuckGo Privacy Browser": "DuckDuckGo",
    ]
    private static let systems = ["Mac": "macOS", "GNU/Linux": "Linux", "Chrome OS": "Chrome OS", "ChromeOS": "Chrome OS"]
    private static let devices = ["Desktop": "desktop", "Laptop": "desktop", "Mobile": "mobile", "Tablet": "tablet"]
    private static let events = ["Outbound Link: Click": "Outbound link", "File Download": "File download"]

    private static func n(_ value: String?) -> Int {
        guard let value, let number = Double(value), number.isFinite, number > 0 else { return 0 }
        return Int(number.rounded())
    }

    /// Turns the CSV files of a Plausible export into daily totals for each report Runlight keeps by day.
    /// `hostnames` are the site's own, so a referrer on one of them is not a source. Cities, kept by Plausible as
    /// GeoNames ids, and custom properties have no place in Runlight and are left out.
    static func read(_ files: [String: String], hostnames: [String], sources: SourceTable) -> PlausibleExport {
        var sums: [String: ImportedRow] = [:]
        var order: [String] = []
        func add(_ day: String, _ dim: String, _ value: String, _ change: (inout ImportedRow) -> Void) {
            guard day.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil, dim.isEmpty || !value.isEmpty else { return }
            let key = "\(day)\u{0}\(dim)\u{0}\(value)"
            if sums[key] == nil {
                sums[key] = ImportedRow(day: day, dim: dim, value: value)
                order.append(key)
            }
            change(&sums[key]!)
        }
        func visit(_ r: [String: String], visits: String? = nil) -> (inout ImportedRow) -> Void {
            let visitors = n(r["visitors"]), count = n(visits ?? r["visits"]), pageviews = n(r["pageviews"])
            let bounced = n(r["bounces"]), duration = n(r["visit_duration"]) * 1000
            return { row in
                row.visitors += visitors
                row.visits += count
                row.pageviews += pageviews
                row.bounced += bounced
                row.duration += duration
            }
        }
        let siteHosts = hostnames.map { SourceTable.stripWww($0) }
        let home = siteHosts.first ?? "example.com"
        var tables: [String] = []
        // Files in a steady order, as a ZIP lists them, so equal rows sum the same way.
        for name in files.keys.sorted() {
            guard let match = name.wholeMatch(of: /(imported_[a-z_]+?)(?:_\d{8}_\d{8})?\.csv/) else { continue }
            let table = String(match.output.1)
            tables.append(table)
            for r in CSV.rows(files[name] ?? "") {
                let day = r["date"] ?? ""
                switch table {
                case "imported_visitors":
                    add(day, "", "", visit(r))
                case "imported_sources":
                    // Read as Runlight reads a visit: its tags, and a referrer, or failing that the source Plausible named.
                    var components = URLComponents()
                    components.queryItems = ["source", "medium", "campaign", "content", "term"].compactMap { tag in
                        r["utm_\(tag)"].flatMap { $0.isEmpty ? nil : URLQueryItem(name: "utm_\(tag)", value: $0) }
                    }
                    // URLSearchParams writes a space as +, and reads + back as one, so the round trip keeps every value.
                    let query = (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
                    let source = r["source"] ?? ""
                    let named = !source.isEmpty && source != "Direct / None" ? source : ""
                    let referrer = r["referrer"].flatMap { $0.isEmpty ? nil : "https://\($0)" }
                        ?? (named.isEmpty ? "" : "https://\(sources.source(forAlias: named)?.hosts.first ?? "unknown.invalid")/")
                    let page = SourceTable.page("https://\(home)/" + (query.isEmpty ? "" : "?\(query)"))
                    let seen = sources.attribute(page, referrer: referrer, siteHosts: siteHosts)
                    let shown = !seen.source.isEmpty ? seen.source : (!named.isEmpty && seen.referrerHost.isEmpty ? named : "")
                    let metrics = visit(r)
                    add(day, "channel", seen.channel, metrics)
                    add(day, "source", shown, metrics)
                    add(day, "referrer", seen.referrerHost == "unknown.invalid" ? "" : seen.referrerHost, metrics)
                    for tag in ["source", "medium", "campaign", "content", "term"] { add(day, "utm_\(tag)", page.utm[tag] ?? "", metrics) }
                case "imported_pages":
                    let visitors = n(r["visitors"]), visits = n(r["visits"]), pageviews = n(r["pageviews"])
                    let engaged = n(r["total_time_on_page"]) * 1000, views = n(r["total_time_on_page_visits"])
                    let scrollSum = n(r["total_scroll_depth"]), scrollN = n(r["total_scroll_depth_visits"])
                    add(day, "page", r["page"] ?? "") { row in
                        row.visitors += visitors
                        row.visits += visits
                        row.pageviews += pageviews
                        row.engaged += engaged
                        row.views += views
                        row.scrollSum += scrollSum
                        row.scrollN += scrollN
                    }
                case "imported_entry_pages":
                    add(day, "entry", r["entry_page"] ?? "", visit(r, visits: r["entrances"]))
                case "imported_exit_pages":
                    add(day, "exit", r["exit_page"] ?? "", visit(r, visits: r["exits"]))
                case "imported_locations":
                    let country = (r["country"] ?? "").uppercased()
                    if country.wholeMatch(of: /[A-Z]{2}/) != nil, country != "ZZ" { add(day, "country", country, visit(r)) }
                    let region = (r["region"] ?? "").uppercased()
                    if region.wholeMatch(of: /[A-Z]{2}-[A-Z0-9]{1,3}/) != nil { add(day, "region", region, visit(r)) }
                case "imported_devices":
                    add(day, "device", devices[r["device"] ?? ""] ?? "", visit(r))
                case "imported_browsers":
                    let browser = browsers[r["browser"] ?? ""] ?? r["browser"] ?? ""
                    add(day, "browser", browser, visit(r))
                    add(day, "browser_version", !browser.isEmpty ? (r["browser_version"] ?? "") : "", visit(r))
                case "imported_operating_systems":
                    let os = systems[r["operating_system"] ?? ""] ?? r["operating_system"] ?? ""
                    add(day, "os", os, visit(r))
                    add(day, "os_version", !os.isEmpty ? (r["operating_system_version"] ?? "") : "", visit(r))
                case "imported_custom_events":
                    let visitors = n(r["visitors"]), count = n(r["events"])
                    add(day, "event", events[r["name"] ?? ""] ?? r["name"] ?? "") { row in
                        row.visitors += visitors
                        row.events += count
                    }
                default:
                    break
                }
            }
        }
        let rows = order.compactMap { sums[$0] }.enumerated().sorted { a, b in a.element.day == b.element.day ? a.offset < b.offset : a.element.day < b.element.day }.map(\.element)
        return PlausibleExport(rows: rows, tables: tables.sorted(), from: rows.first?.day ?? "", to: rows.last?.day ?? "", days: Set(rows.map(\.day)).count)
    }

    /// The rows cut into batches of about 4,000, never splitting a day, so a day is written whole or not at all.
    static func batches(_ rows: [ImportedRow], size: Int = 4000) -> [[ImportedRow]] {
        var out: [[ImportedRow]] = []
        var batch: [ImportedRow] = []
        var index = 0
        while index < rows.count {
            var end = index
            while end < rows.count, rows[end].day == rows[index].day { end += 1 }
            let day = rows[index..<end]
            if !batch.isEmpty, batch.count + day.count > size {
                out.append(batch)
                batch = []
            }
            batch.append(contentsOf: day)
            index = end
        }
        if !batch.isEmpty { out.append(batch) }
        return out
    }
}
