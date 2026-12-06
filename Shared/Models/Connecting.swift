import Foundation

/// Why connecting didn't work, said so the person knows what to fix, next to the field to fix.
struct ConnectError: Error, Equatable, Sendable {
    enum Field: Sendable { case address, token }

    let field: Field
    let message: String

    static let emptyAddress = ConnectError(field: .address, message: "Enter the install's address.")
    static let emptyToken = ConnectError(field: .token, message: "Paste a read-only token.")
    static let notRunlight = ConnectError(field: .address, message: "That address didn't answer like a Runlight install. Check it, including any /runlight on the end.")
    static let tokenRejected = ConnectError(field: .token, message: "Token rejected. Check it was copied whole and hasn't been deleted.")
    static let embedToken = ConnectError(field: .token, message: "This is a dashboard key for a CMS plugin. Make a read-only token in Settings, MCP & API.")
    static let installSecret = ConnectError(field: .token, message: "This is the install's own secret, which can change everything. Make a read-only token in Settings, MCP & API instead.")
    static let alreadyConnected = ConnectError(field: .address, message: "This install is already connected. To give it a new token, use Replace Token under Connections.")

    static func scope(_ scope: String) -> ConnectError {
        ConnectError(field: .token, message: "This token's scope is \u{201C}\(scope)\u{201D}. Make a read-only token in Settings, MCP & API.")
    }

    static func network(_ error: RunlightError) -> ConnectError {
        ConnectError(field: .address, message: error.message)
    }

    static let signInCancelled = ConnectError(field: .address, message: "Signing in was cancelled.")
    static let signInDenied = ConnectError(field: .address, message: "Runlight was not allowed to sign in. Try again and choose Allow.")
    static let olderRunlight = ConnectError(field: .address, message: "This Runlight is older than 0.8.0, which added Sign in with Runlight. Update it, or connect with a token instead.")

    static func signInFailed(_ reason: String) -> ConnectError {
        ConnectError(field: .address, message: "Signing in didn't work: \(reason)")
    }
}

/// The steps of connecting, for the button's label while it works.
enum ConnectStep: Equatable, Sendable {
    case finding, signingIn, checkingToken, loadingSites

    var label: String {
        switch self {
        case .finding: "Finding Runlight…"
        case .signingIn: "Signing in…"
        case .checkingToken: "Checking token…"
        case .loadingSites: "Loading sites…"
        }
    }
}

/// How a connection is doing, shown on its row in Settings and as a banner in the popover.
enum ConnectionStatus: Equatable, Sendable {
    case ok
    case checking
    case tokenRejected
    /// The Keychain has no token for it, as after a token is removed by hand.
    case tokenMissing
    case offline
    case problem(String)

    var isOK: Bool { self == .ok }
    /// Fixed only by a new token.
    var needsToken: Bool { self == .tokenRejected || self == .tokenMissing }
}

/// One install as the app sees it: its details, its sites, and how it's doing.
struct ConnectionState: Identifiable, Equatable, Sendable {
    var connection: Connection
    var sites: [Site]
    var status: ConnectionStatus
    var token: TokenInfo?
    var lastChecked: Date?

    var id: UUID { connection.id }
}

/// One site of one connection: sites from two installs may share an id.
struct SiteKey: Hashable, Codable, Sendable {
    let connection: UUID
    let site: String

    /// "<connection>/<site>", for UserDefaults.
    var storageKey: String { "\(connection.uuidString)/\(site)" }

    init(connection: UUID, site: String) {
        self.connection = connection
        self.site = site
    }

    init?(storageKey: String) {
        guard let slash = storageKey.firstIndex(of: "/"), let id = UUID(uuidString: String(storageKey[..<slash])) else { return nil }
        self.init(connection: id, site: String(storageKey[storageKey.index(after: slash)...]))
    }
}

/// A connection that passed every check, ready to save.
struct VerifiedConnection: Sendable {
    let baseURL: URL
    let info: InstallInfo
    let token: String
    let tokenInfo: TokenInfo
    let sites: [Site]
}

/// Connecting an install, the same way in every app: find where its API is, check the token is a
/// read-only one, and load its sites. Each failure is said next to the field to fix.
enum Connecting {
    @MainActor
    static func verify(address: String, token rawToken: String, session: URLSession, progress: @MainActor (ConnectStep) -> Void = { _ in }) async throws(ConnectError) -> VerifiedConnection {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw .emptyAddress }
        if token.isEmpty { throw .emptyToken }

        progress(.finding)
        let found: (baseURL: URL, info: InstallInfo)
        do {
            found = try await RunlightClient.probe(address, session: session)
        } catch {
            throw error == .notRunlight ? .notRunlight : .network(error)
        }

        progress(.checkingToken)
        let client = RunlightClient(baseURL: found.baseURL, token: token, session: session)
        let tokenInfo: TokenInfo
        do {
            tokenInfo = try await client.tokenInfo()
        } catch where error.isTokenRejected {
            // The install's own secret isn't a token /api/token knows, yet it reads everything.
            if (try? await client.sites()) != nil { throw .installSecret }
            throw .tokenRejected
        } catch {
            throw .network(error)
        }
        // Reading, changing settings with a manage token, and a sign-in all work; a CMS's dashboard key does not.
        switch tokenInfo.scope {
        case .read, .manage, .account: break
        case .embed: throw .embedToken
        case .other(let scope): throw .scope(scope)
        }

        progress(.loadingSites)
        do {
            return VerifiedConnection(baseURL: found.baseURL, info: found.info, token: token, tokenInfo: tokenInfo, sites: try await client.sites())
        } catch where error.isTokenRejected {
            throw .tokenRejected
        } catch {
            throw .network(error)
        }
    }

    static func status(for error: RunlightError) -> ConnectionStatus {
        if error.isTokenRejected { return .tokenRejected }
        if error == .offline { return .offline }
        return .problem(error.message)
    }

    /// Where a connection's site list is cached in the ConnectionStore.
    static func sitesKey(_ id: UUID) -> String { "\(id.uuidString)/sites" }

    /// analytics.joncp.dev, or example.com/runlight for an install inside an app.
    static func name(for baseURL: URL) -> String {
        let host = baseURL.host() ?? baseURL.absoluteString
        let port = baseURL.port.map { ":\($0)" } ?? ""
        let path = baseURL.path == "/" ? "" : baseURL.path
        return host + port + path
    }

    /// The dashboard is served where the API is, and reads the site and period from the query.
    /// `open` names a part of the dashboard to open on, such as `settings:goals`.
    static func dashboardURL(base: URL, site: String, period: Period, open: String? = nil) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        if !components.percentEncodedPath.hasSuffix("/") { components.percentEncodedPath += "/" }
        components.queryItems = [URLQueryItem(name: "site", value: site), URLQueryItem(name: "period", value: period.rawValue)]
            + (open.map { [URLQueryItem(name: "open", value: $0)] } ?? [])
        return components.url
    }
}
