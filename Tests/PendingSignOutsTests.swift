import Foundation
import Testing
@testable import Runlight

/// A sign-out that can't reach its install is kept, its token in the vault and never in UserDefaults, and goes
/// once a later try works or the install says the token is already gone.
@Suite(.serialized)
struct PendingSignOutsTests {
    final class Install: @unchecked Sendable {
        var answer = 0
        var deletes = 0
    }

    /// A URLProtocol that answers DELETE /api/token as the test says: 0 means the network is down.
    final class Stub: URLProtocol {
        nonisolated(unsafe) static var install = Install()
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.install.deletes += 1
            if Self.install.answer == 0 {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: Self.install.answer, httpVersion: nil, headerFields: ["content-type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(Self.install.answer == 401 ? #"{"error":"Unauthorized","code":"unauthorized"}"# .utf8 : #"{"ok":true}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func pending(_ defaults: UserDefaults, _ vault: MemoryVault) -> PendingSignOuts {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return PendingSignOuts(vault: vault, defaults: defaults, session: URLSession(configuration: configuration))
    }

    @Test func anOfflineSignOutIsKeptAndTriedAgain() async {
        Stub.install = Install()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let vault = MemoryVault()
        let signOuts = pending(defaults, vault)
        await signOuts.signOut(baseURL: URL(string: "https://x.test")!, token: "rl_secret")
        #expect(!signOuts.isEmpty)
        // The address is kept in settings, never the token.
        #expect(!(defaults.dictionary(forKey: "pendingSignOuts")?.description.contains("rl_secret") ?? true))
        await signOuts.retry()
        #expect(!signOuts.isEmpty)
        Stub.install.answer = 200
        await signOuts.retry()
        #expect(signOuts.isEmpty)
        #expect(Stub.install.deletes == 3)
    }

    @Test func aTokenAlreadyGoneIsForgotten() async {
        Stub.install = Install()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let signOuts = pending(defaults, MemoryVault())
        await signOuts.signOut(baseURL: URL(string: "https://x.test")!, token: "rl_secret")
        Stub.install.answer = 401
        await signOuts.retry()
        #expect(signOuts.isEmpty)
    }

    @Test func aSignOutThatWorksAtOnceKeepsNothing() async {
        Stub.install = Install()
        Stub.install.answer = 200
        let signOuts = pending(UserDefaults(suiteName: UUID().uuidString)!, MemoryVault())
        await signOuts.signOut(baseURL: URL(string: "https://x.test")!, token: "rl_secret")
        #expect(signOuts.isEmpty)
    }
}
