import AuthenticationServices
import CryptoKit
import Foundation

/// Sign in with Runlight: the app registers itself with the install, opens its sign-in and consent
/// page in Safari (an ASWebAuthenticationSession, so the app never sees the password), and swaps the
/// code it gets back for a token that acts as the person who signed in. PKCE keeps the code useless to
/// anything but this app, even if another app on the device claims the same address scheme.
enum SignIn {
    /// Where Runlight sends the answer: this app's own scheme, which every Runlight from 0.8.0 accepts.
    static let scheme = "sh.runlight.mac"
    static let redirect = "\(scheme):/oauth"

    /// Signs in to the install at `baseURL` (where its API is mounted, without /api) and returns the token.
    @MainActor
    static func token(baseURL: URL, appName: String, session: URLSession, anchor: ASPresentationAnchor) async throws(ConnectError) -> String {
        let client = try await register(baseURL: baseURL, appName: appName, session: session)
        let verifier = Self.verifier()
        let state = UUID().uuidString
        let page = authorizeURL(baseURL: baseURL, client: client, challenge: challenge(for: verifier), state: state)
        let answer = try await browse(page, anchor: anchor)
        let code = try Self.code(from: answer, state: state)
        return try await exchange(baseURL: baseURL, client: client, code: code, verifier: verifier, session: session)
    }

    // MARK: Steps

    /// Registers the app. Registration stores nothing on the install, so asking each time is free.
    static func register(baseURL: URL, appName: String, session: URLSession) async throws(ConnectError) -> String {
        var request = URLRequest(url: baseURL.appending(path: "oauth/register"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["client_name": appName, "redirect_uris": [redirect]])
        let (data, status) = try await send(request, session: session)
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 201, let client = body?["client_id"] as? String { return client }
        // A Runlight before 0.8.0 only takes https addresses, and one without OAuth answers 404.
        if status == 400 && body?["error"] as? String == "invalid_redirect_uri" || status == 404 { throw .olderRunlight }
        throw .signInFailed(body?["error_description"] as? String ?? "the install answered \(status)")
    }

    static func authorizeURL(baseURL: URL, client: String, challenge: String, state: String) -> URL {
        var components = URLComponents(url: baseURL.appending(path: "oauth/authorize"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: client),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "scope", value: "account"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    /// The code from the address Runlight sent the browser back to, once the state matches the one sent.
    static func code(from answer: URL, state: String) throws(ConnectError) -> String {
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if value("error") == "access_denied" { throw .signInDenied }
        if let error = value("error") { throw .signInFailed(value("error_description") ?? error) }
        guard value("state") == state, let code = value("code"), !code.isEmpty else { throw .signInFailed("the answer did not match this sign-in") }
        return code
    }

    static func exchange(baseURL: URL, client: String, code: String, verifier: String, session: URLSession) async throws(ConnectError) -> String {
        var request = URLRequest(url: baseURL.appending(path: "oauth/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "client_id", value: client),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "code_verifier", value: verifier),
        ]
        // The form encoding of + and & inside values, which URLComponents leaves alone in a query.
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, status) = try await send(request, session: session)
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200, let token = body?["access_token"] as? String { return token }
        throw .signInFailed(body?["error_description"] as? String ?? "the install answered \(status)")
    }

    // MARK: PKCE

    /// A random verifier of 43 URL-safe characters, as RFC 7636 asks.
    static func verifier() -> String {
        // The system's secure generator, which cannot fail and leave the verifier all zeros.
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return base64url(Data(bytes))
    }

    static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // MARK: Plumbing

    private static func send(_ request: URLRequest, session: URLSession) async throws(ConnectError) -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            throw .network(RunlightError.from(error))
        } catch {
            throw .signInFailed(error.localizedDescription)
        }
    }

    /// Opens the sign-in page in Safari's sheet and waits for Runlight to send it back to the app.
    @MainActor
    private static func browse(_ url: URL, anchor: ASPresentationAnchor) async throws(ConnectError) -> URL {
        // The session and what it presents on are held until it answers, then let go.
        let holder = Holder(anchor: anchor)
        let result: Result<URL, ConnectError> = await withCheckedContinuation { continuation in
            // @Sendable keeps this off the main actor: with another default browser the answer comes
            // back on an XPC queue, where a main-actor closure traps under Swift 6.
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { @Sendable answer, error in
                DispatchQueue.main.async { holder.session = nil }
                if let answer {
                    continuation.resume(returning: .success(answer))
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(returning: .failure(.signInCancelled))
                } else {
                    continuation.resume(returning: .failure(.signInFailed(error?.localizedDescription ?? "no answer came back")))
                }
            }
            holder.session = session
            session.presentationContextProvider = holder
            // The browser's own sign-ins and saved passwords are welcome here.
            session.prefersEphemeralWebBrowserSession = false
            if !session.start() {
                holder.session = nil
                continuation.resume(returning: .failure(.signInFailed("Safari could not open the sign-in page")))
            }
        }
        return try result.get()
    }

    private final class Holder: NSObject, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {
        let anchor: ASPresentationAnchor
        var session: ASWebAuthenticationSession?
        init(anchor: ASPresentationAnchor) { self.anchor = anchor }
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }
    }
}

extension Connecting {
    /// Finds the install at an address and signs in to it, returning its API's address and the token.
    @MainActor
    static func signIn(address: String, appName: String, session: URLSession, anchor: ASPresentationAnchor, progress: @MainActor (ConnectStep) -> Void = { _ in }) async throws(ConnectError) -> (baseURL: URL, token: String) {
        if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw .emptyAddress }
        progress(.finding)
        let found: (baseURL: URL, info: InstallInfo)
        do {
            found = try await RunlightClient.probe(address, session: session)
        } catch {
            throw error == .notRunlight ? .notRunlight : .network(error)
        }
        progress(.signingIn)
        return (found.baseURL, try await SignIn.token(baseURL: found.baseURL, appName: appName, session: session, anchor: anchor))
    }
}
