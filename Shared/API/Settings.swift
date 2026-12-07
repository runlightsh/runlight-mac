import Foundation

/// A share link: a read-only dashboard for one site at its own address.
struct SiteShare: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let site: String
    var name: String
    var createdAt: Date?
    /// The share's path on the install, like /share/abc.
    let path: String
}

/// Someone who gets a site's numbers by email, weekly or monthly.
struct ReportRecipient: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let site: String
    let email: String
    let frequency: String
    let lang: String
    var lastSentAt: Date?
}

/// A token for the API or MCP, never with its secret, which the install shows once.
struct APIToken: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    /// Empty for every site.
    let site: String
    var scope: String?
    let hint: String
    var createdAt: Date?
    var lastUsedAt: Date?
}

/// Someone with an account on the install.
struct Person: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let email: String
    let role: String
    /// Set for someone kept to one site.
    var site: String?
    var createdAt: Date?
    var twoFactor: Bool?
}

/// Someone invited who has not chosen a password yet.
struct Invite: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let email: String
    let role: String
    var site: String?
    var invitedBy: String?
    var expiresAt: Date?
}

struct PeopleResponse: Codable, Sendable {
    let people: [Person]
    var invites: [Invite]?
}

/// An invite just made: its link, and whether it went out by email.
struct InviteSent: Codable, Sendable {
    let invite: Invite
    let link: String
    let emailed: Bool
    var mailError: String?
}

/// Whether requests to a link domain reach Runlight, and where its DNS should point if not.
struct DomainCheck: Codable, Sendable {
    struct Target: Codable, Sendable {
        let host: String
        let addresses: [String]
    }

    let domain: String
    let working: Bool
    let reason: String
    var target: Target?
}

/// The mail service email reports and invites go out through. Keys are never returned.
struct MailState: Codable, Sendable {
    struct Service: Codable, Sendable, Identifiable {
        struct Field: Codable, Sendable {
            let name: String
            let label: String
            var secret: Bool?
            var options: [String]?
            var optional: Bool?
            var placeholder: String?
        }

        let id: String
        let name: String
        let fields: [Field]
    }

    /// `code`, `dashboard`, `app`, or nil when none is set.
    var source: String?
    let service: String
    let from: String
    let fromName: String
    let fields: [String: String]
    /// Which secret fields have a saved value.
    let saved: [String]
    let services: [Service]
}

/// The dashboard assistant's setup. Owners and admins see the provider and model, never the key.
struct AssistantState: Codable, Sendable {
    struct Provider: Codable, Sendable, Identifiable {
        let id: String
        let name: String
        let baseUrl: String
        let model: String
        /// `yes`, `no`, or `optional`.
        let key: String
    }

    let configured: Bool
    var provider: String?
    var model: String?
    var baseUrl: String?
    var keySaved: Bool?
    var providers: [Provider]?
    var viewerDaily: Int?
}

/// One turn of the assistant chat.
struct ChatMessage: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    let role: String
    let content: String

    private enum CodingKeys: String, CodingKey { case role, content }
}

struct ChatReply: Codable, Sendable {
    let reply: String
    /// The reports the assistant read to answer.
    var tools: [String]?
    /// A note from the install, such as how many questions are left today.
    var notice: String?
    /// A change the assistant drafted for the person to confirm, as loose JSON. `AssistantDraft` checks it.
    var action: JSONValue?
}

/// Any JSON value, for answers whose shape is checked after reading.
enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] } else { return nil }
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
    var number: Double? { if case .number(let value) = self { value } else { nil } }
    var array: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
}

/// A change the assistant drafted. Model output is untrusted, so only these fields reach the install's own
/// creation calls, checked as the dashboard checks them, and an invite or a report only to an address the person
/// typed themselves.
enum AssistantDraft: Equatable, Sendable {
    case goal(GoalInput)
    case funnel(FunnelInput)
    case invite(email: String, role: String)
    case report(email: String, frequency: String, lang: String)
    case share(name: String)

    static func typedEmails(_ messages: [ChatMessage]) -> Set<String> {
        var found = Set<String>()
        let pattern = /[^\s@<>()\[\]{}"'`,;:]+@[^\s@<>()\[\]{}"'`,;:]+/
        for message in messages where message.role == "user" {
            for match in message.content.matches(of: pattern) {
                var email = String(match.output)
                while email.hasSuffix(".") { email.removeLast() }
                found.insert(email.lowercased())
            }
        }
        return found
    }

    init?(_ raw: JSONValue?, typed: Set<String>) {
        guard let raw, case .object = raw else { return nil }
        func text(_ key: String, _ max: Int) -> String {
            guard let value = raw[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), value.count <= max else { return "" }
            return value
        }
        let action = raw["action"]?.string
        let name = text("name", 80)
        let email = text("email", 254)
        let emailShaped = email.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) != nil
        if action == "invite" || action == "report", !typed.contains(email.lowercased()) { return nil }
        switch action {
        case "share":
            guard !name.isEmpty else { return nil }
            self = .share(name: name)
        case "invite":
            guard emailShaped, let role = raw["role"]?.string, role == "member" || role == "viewer" else { return nil }
            self = .invite(email: email, role: role)
        case "report":
            guard emailShaped, let frequency = raw["frequency"]?.string, frequency == "weekly" || frequency == "monthly",
                  let lang = raw["lang"]?.string, ["en", "fr", "de", "es", "pt"].contains(lang) else { return nil }
            self = .report(email: email, frequency: frequency, lang: lang)
        case "funnel":
            guard !name.isEmpty, let steps = raw["steps"]?.array, (2...8).contains(steps.count) else { return nil }
            var input = FunnelInput()
            input.name = name
            input.steps = []
            for step in steps {
                guard let kind = step["kind"]?.string, kind == "page" || kind == "event",
                      let match = step["match"]?.string?.trimmingCharacters(in: .whitespaces), !match.isEmpty, match.count <= 500 else { return nil }
                input.steps.append(.init(kind: kind, match: match))
            }
            self = .funnel(input)
        case "goal":
            let match = text("match", 500)
            guard !name.isEmpty, !match.isEmpty, let kind = raw["kind"]?.string, ["page", "event", "click"].contains(kind) else { return nil }
            let mode = raw["valueMode"]?.string ?? "none"
            guard ["none", "fixed", "prop"].contains(mode) else { return nil }
            let clickBy = raw["clickBy"]?.string
            if kind == "click", clickBy != "selector", clickBy != "link" { return nil }
            let currency = text("currency", 3)
            if mode != "none", currency.wholeMatch(of: /[A-Z]{3}/) == nil { return nil }
            var input = GoalInput()
            input.name = name
            input.kind = kind
            input.match = match
            input.clickBy = kind == "click" ? (clickBy == "link" ? "link" : "selector") : nil
            input.valueMode = mode
            input.currency = currency.isEmpty ? "USD" : currency
            if mode == "fixed" {
                guard let value = raw["value"]?.number, value.isFinite, value >= 0, value < 1e9 else { return nil }
                input.value = (value * 100).rounded() / 100
            }
            if mode == "prop" {
                let prop = text("valueProp", 40)
                guard kind == "event", prop.wholeMatch(of: /[A-Za-z0-9_.-]{1,40}/) != nil else { return nil }
                input.valueProp = prop
            }
            self = .goal(input)
        default:
            return nil
        }
    }
}

private struct Empty: Encodable {}

extension RunlightClient {
    // MARK: The site

    struct SitePatch: Encodable {
        var name: String?
        var timezone: String?
        var retentionMonths: Int??
        var privacySignals: Bool?
        var vitals: Bool?

        private enum CodingKeys: String, CodingKey { case name, timezone, retentionMonths, privacySignals, vitals }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeIfPresent(timezone, forKey: .timezone)
            // A double optional: absent leaves it, nil keeps everything.
            if let retentionMonths {
                if let months = retentionMonths { try container.encode(months, forKey: .retentionMonths) } else { try container.encodeNil(forKey: .retentionMonths) }
            }
            try container.encodeIfPresent(privacySignals, forKey: .privacySignals)
            try container.encodeIfPresent(vitals, forKey: .vitals)
        }
    }

    func updateSite(_ id: String, _ patch: SitePatch) async throws(RunlightError) -> Site {
        struct Answer: Decodable { let site: Site }
        let answer: Answer = try await written("PATCH", "/api/sites/\(Self.escape(id))", site: nil, patch)
        return answer.site
    }

    /// Deletes a site and everything recorded for it. A signed-in account must give its password.
    func deleteSite(_ id: String, password: String?) async throws(RunlightError) {
        try await remove("/api/sites/\(Self.escape(id))", site: nil, password.map { ["password": $0] } ?? [:])
    }

    // MARK: Sharing

    func shares(site: String) async throws(RunlightError) -> [SiteShare] {
        struct Answer: Decodable { let shares: [SiteShare] }
        let answer: Answer = try await get("/api/shares", ["site": site])
        return answer.shares
    }

    func addShare(site: String, name: String) async throws(RunlightError) {
        try await write("POST", "/api/shares", site: site, ["name": name])
    }

    func renameShare(site: String, id: String, name: String) async throws(RunlightError) {
        try await write("PATCH", "/api/shares/\(Self.escape(id))", site: site, ["name": name])
    }

    func deleteShare(site: String, id: String) async throws(RunlightError) {
        try await remove("/api/shares/\(Self.escape(id))", site: site)
    }

    // MARK: Email reports

    func reports(site: String) async throws(RunlightError) -> (recipients: [ReportRecipient], languages: [String]) {
        struct Answer: Decodable {
            let reports: [ReportRecipient]
            var languages: [String]?
        }
        let answer: Answer = try await get("/api/reports", ["site": site])
        return (answer.reports, answer.languages ?? ["en"])
    }

    func addReport(site: String, email: String, frequency: String, lang: String) async throws(RunlightError) {
        try await write("POST", "/api/reports", site: site, ["email": email, "frequency": frequency, "lang": lang])
    }

    func deleteReport(site: String, id: String) async throws(RunlightError) {
        try await remove("/api/reports/\(Self.escape(id))", site: site)
    }

    func sendReport(site: String, id: String) async throws(RunlightError) {
        try await write("POST", "/api/reports/\(Self.escape(id))/send", site: site, Empty())
    }

    // MARK: Link domains

    func linkDomains(site: String) async throws(RunlightError) -> [String] {
        struct Answer: Decodable { let domains: [String] }
        let answer: Answer = try await get("/api/link-domains", ["site": site])
        return answer.domains
    }

    func addLinkDomain(site: String, domain: String) async throws(RunlightError) {
        try await write("POST", "/api/link-domains", site: site, ["domain": domain])
    }

    func checkLinkDomain(site: String, domain: String) async throws(RunlightError) -> DomainCheck {
        try await get("/api/link-domains/\(Self.escape(domain))/check", ["site": site])
    }

    func removeLinkDomain(site: String, domain: String) async throws(RunlightError) {
        try await remove("/api/link-domains/\(Self.escape(domain))", site: site)
    }

    // MARK: People

    func people() async throws(RunlightError) -> PeopleResponse {
        try await get("/api/people")
    }

    /// Invites someone to one site, or to every site when `site` is nil.
    func invite(email: String, role: String, site: String?) async throws(RunlightError) -> InviteSent {
        struct Body: Encodable {
            let email: String
            let role: String
            var site: String?
            var allSites: Bool?
        }
        return try await written("POST", "/api/people", site: nil, Body(email: email, role: role, site: site, allSites: site == nil ? true : nil))
    }

    func resendInvite(id: String) async throws(RunlightError) -> InviteSent {
        try await written("POST", "/api/invites/\(Self.escape(id))/resend", site: nil, Empty())
    }

    func cancelInvite(id: String) async throws(RunlightError) {
        try await remove("/api/invites/\(Self.escape(id))", site: nil)
    }

    func setRole(person id: String, role: String) async throws(RunlightError) {
        try await write("PATCH", "/api/people/\(Self.escape(id))", site: nil, ["role": role])
    }

    func removePerson(id: String) async throws(RunlightError) {
        try await remove("/api/people/\(Self.escape(id))", site: nil)
    }

    // MARK: Tokens

    func tokens() async throws(RunlightError) -> [APIToken] {
        struct Answer: Decodable { let tokens: [APIToken] }
        let answer: Answer = try await get("/api/tokens")
        return answer.tokens
    }

    /// Makes a token and returns its secret, which the install shows only this once.
    func createToken(name: String, site: String, scope: String) async throws(RunlightError) -> String {
        struct Answer: Decodable { let secret: String }
        let answer: Answer = try await written("POST", "/api/tokens", site: nil, ["name": name, "site": site, "scope": scope])
        return answer.secret
    }

    func deleteAPIToken(id: String) async throws(RunlightError) {
        try await remove("/api/tokens/\(Self.escape(id))", site: nil)
    }

    // MARK: Mail

    func mail() async throws(RunlightError) -> MailState {
        try await get("/api/mail")
    }

    func saveMail(_ fields: [String: String]) async throws(RunlightError) {
        try await write("PUT", "/api/mail", site: nil, fields)
    }

    func removeMail() async throws(RunlightError) {
        try await remove("/api/mail", site: nil)
    }

    func testMail(to: String) async throws(RunlightError) {
        try await write("POST", "/api/mail/test", site: nil, ["to": to, "lang": "en"])
    }

    // MARK: The assistant

    func assistant() async throws(RunlightError) -> AssistantState {
        try await get("/api/assistant")
    }

    func saveAssistant(provider: String, model: String, baseUrl: String, key: String) async throws(RunlightError) {
        try await write("PUT", "/api/assistant", site: nil, ["provider": provider, "model": model, "baseUrl": baseUrl, "key": key])
    }

    func removeAssistant() async throws(RunlightError) {
        try await remove("/api/assistant", site: nil)
    }

    func saveAssistantLimit(_ viewerDaily: Int) async throws(RunlightError) {
        try await write("PUT", "/api/assistant/limits", site: nil, ["viewerDaily": viewerDaily])
    }

    /// Asks the assistant about a site, with the conversation so far ending in the question. `view` says in words
    /// what the screen shows, like "the last 30 days", as the dashboard sends it.
    func ask(site: String, messages: [ChatMessage], view: String) async throws(RunlightError) -> ChatReply {
        struct Body: Encodable {
            let site: String
            let messages: [ChatMessage]
            let view: String
            let language: String
        }
        return try await written("POST", "/api/assistant/chat", site: nil, Body(site: site, messages: messages, view: view, language: "en"))
    }
}

extension RunlightClient {
    // MARK: Your account

    /// The signed-in person's own account. Only an app signed in with Runlight has one.
    func account() async throws(RunlightError) -> Person {
        struct Answer: Decodable { let account: Person }
        let answer: Answer = try await get("/api/account")
        return answer.account
    }

    /// Changes your password, which ends every sign-in, this app's included. With `revokeTokens`, the tokens you made stop too.
    func changePassword(current: String, next: String, revokeTokens: Bool) async throws(RunlightError) {
        struct Body: Encodable {
            let current: String
            let next: String
            var revokeTokens: Bool?
        }
        try await write("POST", "/api/account/password", site: nil, Body(current: current, next: next, revokeTokens: revokeTokens ? true : nil))
    }

    /// Ends every sign-in to your account, in browsers and apps, this app's included.
    func signOutEverywhere() async throws(RunlightError) {
        try await write("POST", "/api/account/sign-out-everywhere", site: nil, [String: String]())
    }

    struct TwoFactorStart: Decodable, Sendable {
        let secret: String
        let uri: String
    }

    func startTwoFactor(password: String) async throws(RunlightError) -> TwoFactorStart {
        try await written("POST", "/api/account/2fa/start", site: nil, ["password": password])
    }

    /// Confirms the first code and answers the recovery codes, shown only this once.
    func confirmTwoFactor(code: String) async throws(RunlightError) -> [String] {
        struct Answer: Decodable { let recovery: [String] }
        let answer: Answer = try await written("POST", "/api/account/2fa/confirm", site: nil, ["code": code])
        return answer.recovery
    }

    func newRecoveryCodes(password: String) async throws(RunlightError) -> [String] {
        struct Answer: Decodable { let recovery: [String] }
        let answer: Answer = try await written("POST", "/api/account/2fa/recovery", site: nil, ["password": password])
        return answer.recovery
    }

    func disableTwoFactor(password: String) async throws(RunlightError) {
        try await write("POST", "/api/account/2fa/disable", site: nil, ["password": password])
    }

    // MARK: The team, for the owner and admins

    /// Turns off someone else's two-factor sign-in, for a person who lost their phone and recovery codes.
    func resetTwoFactor(person id: String, password: String) async throws(RunlightError) {
        try await remove("/api/people/\(Self.escape(id))/2fa", site: nil, ["password": password])
    }

    /// Hands the whole install to an admin of every site, and makes you an admin. The owner only.
    func handOver(to id: String, password: String) async throws(RunlightError) {
        try await write("POST", "/api/people/\(Self.escape(id))/owner", site: nil, ["password": password])
    }

    // MARK: Sites

    /// Adds a site, where the install keeps its sites in the dashboard, as the standalone server does. Hostnames
    /// are one or more domains, separated by commas.
    func addSite(name: String, hostnames: String, timezone: String) async throws(RunlightError) -> Site {
        struct Answer: Decodable { let site: Site }
        let answer: Answer = try await written("POST", "/api/sites", site: nil, ["name": name, "hostnames": hostnames, "timezone": timezone])
        return answer.site
    }
}
