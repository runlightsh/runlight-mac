import Foundation
import Testing
@testable import Runlight

/// Sign in with Runlight, step by step, against a pretend install. The browser in the middle is
/// Safari's and can't run here, so the steps either side of it are checked on their own.
struct SignInTests {
    @Test func theChallengeIsTheVerifiersHashAsRFC7636Says() {
        // The example in RFC 7636, appendix B.
        #expect(SignIn.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let verifier = SignIn.verifier()
        #expect(verifier.count == 43)
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(SignIn.verifier() != verifier)
    }

    @Test func theConsentPageAsksToSignInAsThePerson() throws {
        let url = SignIn.authorizeURL(baseURL: URL(string: "https://example.com/runlight")!, client: "abc", challenge: "xyz", state: "s1")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.path == "/runlight/oauth/authorize")
        #expect(items["scope"] == "account")
        #expect(items["redirect_uri"] == "sh.runlight.mac:/oauth")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"] == "xyz")
        #expect(items["state"] == "s1")
        #expect(items["client_id"] == "abc")
    }

    @Test func theAnswerGivesTheCodeOnlyForThisSignIn() throws {
        #expect(try SignIn.code(from: URL(string: "sh.runlight.mac:/oauth?code=c0de&state=s1")!, state: "s1") == "c0de")
        #expect(throws: ConnectError.signInDenied) { try SignIn.code(from: URL(string: "sh.runlight.mac:/oauth?error=access_denied&state=s1")!, state: "s1") }
        #expect(throws: ConnectError.self) { try SignIn.code(from: URL(string: "sh.runlight.mac:/oauth?code=c0de&state=other")!, state: "s1") }
        #expect(throws: ConnectError.self) { try SignIn.code(from: URL(string: "sh.runlight.mac:/oauth?state=s1")!, state: "s1") }
    }

    @Test func registeringNamesTheAppAndItsOwnAddress() async throws {
        let server = StubServer()
        server.on("POST", "/runlight/oauth/register") { _ in .init(status: 201, body: Data(#"{"client_id":"client-1"}"#.utf8)) }
        let client = try await SignIn.register(baseURL: server.baseURL.appending(path: "runlight"), appName: "Runlight for Mac", session: server.session)
        #expect(client == "client-1")
        let body = try #require(server.requestBodies.last)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["client_name"] as? String == "Runlight for Mac")
        #expect(sent["redirect_uris"] as? [String] == ["sh.runlight.mac:/oauth"])
    }

    @Test func aRunlightBeforeSignInSaysSo() async throws {
        let older = StubServer()
        older.on("POST", "/oauth/register") { _ in .init(status: 400, body: Data(#"{"error":"invalid_redirect_uri","error_description":"Register at least one https redirect address"}"#.utf8)) }
        await #expect(throws: ConnectError.olderRunlight) { try await SignIn.register(baseURL: older.baseURL, appName: "Runlight for Mac", session: older.session) }
        // One with no OAuth at all answers 404.
        let none = StubServer()
        await #expect(throws: ConnectError.olderRunlight) { try await SignIn.register(baseURL: none.baseURL, appName: "Runlight for Mac", session: none.session) }
    }

    @Test func theCodeIsSwappedForATokenWithTheVerifier() async throws {
        let server = StubServer()
        server.on("POST", "/oauth/token") { _ in .init(status: 200, body: Data(#"{"access_token":"rl_signed_in","token_type":"Bearer","scope":"account"}"#.utf8)) }
        let token = try await SignIn.exchange(baseURL: server.baseURL, client: "client-1", code: "c0de", verifier: "v+1", session: server.session)
        #expect(token == "rl_signed_in")
        let form = String(decoding: try #require(server.requestBodies.last), as: UTF8.self)
        let fields = Dictionary(uniqueKeysWithValues: (URLComponents(string: "?\(form)")?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(fields["grant_type"] == "authorization_code")
        #expect(fields["code"] == "c0de")
        #expect(fields["client_id"] == "client-1")
        #expect(fields["redirect_uri"] == "sh.runlight.mac:/oauth")
        #expect(fields["code_verifier"] == "v+1", "a plus sign arrives as itself, not a space")

        let refused = StubServer()
        refused.on("POST", "/oauth/token") { _ in .init(status: 400, body: Data(#"{"error":"invalid_grant","error_description":"The code has expired or was already used"}"#.utf8)) }
        await #expect(throws: ConnectError.signInFailed("The code has expired or was already used")) {
            try await SignIn.exchange(baseURL: refused.baseURL, client: "c", code: "c", verifier: "v", session: refused.session)
        }
    }
}
