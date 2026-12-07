import Foundation

/// Where a visit came from, worked out exactly as Runlight's sources.ts does, from the same table of known sources
/// (Phone/Resources/sources.json, generated from Runlight by scripts/imports/sources.mts).
struct Attribution: Equatable, Sendable {
    var referrerHost = ""
    var referrerPath = ""
    var source = ""
    var channel = "Direct"
}

struct SourceTable: Sendable {
    struct Source: Codable, Sendable {
        let name: String
        let kind: String
        let hosts: [String]
        var aliases: [String]?
    }

    private struct Pattern: Codable, Sendable {
        let pattern: String
        let name: String?
        let kind: String
    }

    private struct File: Codable {
        let sources: [Source]
        let patterns: [Pattern]
    }

    private let byHost: [String: Source]
    private let byAlias: [String: Source]
    private let patterns: [(regex: NSRegularExpression, name: String?, kind: String)]

    init(json: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: json)
        var hosts: [String: Source] = [:]
        var aliases: [String: Source] = [:]
        for source in file.sources {
            for host in source.hosts { hosts[host] = source }
            for alias in source.aliases ?? [] { aliases[alias] = source }
        }
        byHost = hosts
        byAlias = aliases
        patterns = try file.patterns.map { (try NSRegularExpression(pattern: $0.pattern), $0.name, $0.kind) }
    }

    /// The table the app ships with.
    static let bundled: SourceTable? = Bundle.main.url(forResource: "sources", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? SourceTable(json: $0) }

    static func stripWww(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// The most specific known source for a host, mail.google.com before google.com, then hosts known by their shape.
    func source(forHost host: String) -> Source? {
        let clean = Self.stripWww(host)
        var candidate = clean
        while candidate.contains(".") {
            if let found = byHost[candidate] { return found }
            candidate = String(candidate[candidate.index(after: candidate.firstIndex(of: ".")!)...])
        }
        for rule in patterns where rule.regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)) != nil {
            return Source(name: rule.name ?? clean, kind: rule.kind, hosts: [])
        }
        return nil
    }

    func source(forAlias value: String) -> Source? {
        let key = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return byAlias[key] ?? byHost[Self.stripWww(key)]
    }

    private static var paidMediums: Regex<(Substring, Substring)> { /^(cpc|ppc|paid|paidsearch|paid_search|paid-search|sem|cpm|cpv|display|banner|retargeting)$/ }
    private static var emailMediums: Regex<(Substring, Substring)> { /^(e-?mail|newsletter|mail)$/ }
    private static var socialMediums: Regex<(Substring, Substring)> { /^(social|social-network|social-media|sm|social_network|social_media|paid_social|paid-social|paidsocial)$/ }
    private static let clickIDs = ["gclid", "gbraid", "wbraid", "dclid", "fbclid", "msclkid", "ttclid", "twclid", "li_fat_id", "yclid"]

    /// A landing page's host and tags, as parsePage reads them.
    struct Page: Sendable {
        var hostname = ""
        var utm: [String: String] = [:]
        var ref = ""
        var paid = false
    }

    /// JavaScript's trim(): its whitespace and line terminators, the byte order mark among them.
    private static let jsSpace = CharacterSet(charactersIn: "\t\n\u{0B}\u{0C}\r \u{A0}\u{1680}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
        .union(CharacterSet(charactersIn: "\u{2000}"..."\u{200A}"))

    /// A query value as Runlight stores it: tidied, trimmed, and cut to 200 characters counted as code points.
    private static func clip(_ text: String?) -> String {
        let tidy = (text ?? "").replacingOccurrences(of: "\u{0}", with: "").trimmingCharacters(in: jsSpace)
        return String(String.UnicodeScalarView(tidy.unicodeScalars.prefix(200)))
    }

    static func page(_ address: String) -> Page {
        var page = Page()
        guard let url = WebURL.parse(address) else { return page }
        let items = url.parameters
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        page.hostname = stripWww(url.host)
        for tag in ["source", "medium", "campaign", "term", "content"] { page.utm[tag] = clip(value("utm_\(tag)")) }
        page.utm["medium"] = page.utm["medium"]?.lowercased()
        page.ref = clip(value("ref") ?? value("source"))
        page.paid = clickIDs.contains { name in items.contains { $0.name == name } }
        return page
    }

    /// Where a visit came from. `siteHosts` are the site's own hostnames, whose referrers are moves within the site.
    func attribute(_ page: Page, referrer: String, siteHosts: [String]) -> Attribution {
        var result = Attribution()
        if !referrer.isEmpty, let url = WebURL.parse(referrer), ["http", "https", "android-app"].contains(url.scheme) {
            let host = Self.stripWww(url.host)
            if host != page.hostname, !siteHosts.contains(host) {
                result.referrerHost = host
                result.referrerPath = url.scheme == "android-app" || host.isEmpty ? "" : String(url.path.prefix(500))
            }
        }
        let utmSource = page.utm["source"] ?? ""
        let medium = page.utm["medium"] ?? ""
        let tagged = utmSource.isEmpty ? page.ref : utmSource
        let known = !tagged.isEmpty ? source(forAlias: tagged) : !result.referrerHost.isEmpty ? source(forHost: result.referrerHost) : nil
        result.source = known?.name ?? (tagged.isEmpty ? result.referrerHost : tagged)
        let kind = known?.kind ?? (result.referrerHost.isEmpty ? nil : source(forHost: result.referrerHost)?.kind)
        if (page.paid || medium.wholeMatch(of: Self.paidMediums) != nil) && kind == "search" { result.channel = "Paid Search" }
        else if kind == "ai" { result.channel = "AI" }
        else if medium.wholeMatch(of: Self.emailMediums) != nil || kind == "email" { result.channel = "Email" }
        else if kind == "search" { result.channel = "Organic Search" }
        else if medium.wholeMatch(of: Self.socialMediums) != nil || kind == "social" { result.channel = "Social" }
        else if !utmSource.isEmpty || !medium.isEmpty || !(page.utm["campaign"] ?? "").isEmpty { result.channel = "Campaign" }
        else if !result.referrerHost.isEmpty || !page.ref.isEmpty { result.channel = "Referral" }
        else { result.channel = "Direct" }
        return result
    }
}
