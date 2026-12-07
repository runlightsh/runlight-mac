import Foundation
import Testing
@testable import Runlight

/// The settings screens' calls against a throwaway install, only when asked, with a token that may make changes:
///   TEST_RUNNER_RUNLIGHT_WRITE_URL=http://127.0.0.1:4391 TEST_RUNNER_RUNLIGHT_WRITE_TOKEN=rl_... xcodebuild test ...
/// Never point it at a real install.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_TOKEN"] != nil), .serialized)
struct SettingsLiveTests {
    let client = RunlightClient(
        baseURL: URL(string: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_URL"] ?? "http://127.0.0.1:4391")!,
        token: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_TOKEN"] ?? ""
    )

    func site() async throws -> Site {
        try #require(try await client.sites().first)
    }

    @Test func theSiteCanBeRenamedAndItsDataSettingsChanged() async throws {
        let site = try await site()
        var changed = try await client.updateSite(site.id, .init(name: "Renamed by the phone", timezone: "Europe/Lisbon"))
        #expect(changed.name == "Renamed by the phone")
        #expect(changed.timezone == "Europe/Lisbon")
        // The answer leaves out the data settings, so they're read back from the sites, as the app does.
        _ = try await client.updateSite(site.id, .init(retentionMonths: .some(12), privacySignals: true, vitals: true))
        changed = try #require(try await client.sites().first { $0.id == site.id })
        #expect(changed.retentionMonths == 12)
        #expect(changed.privacySignals == true)
        #expect(changed.vitals == true)
        _ = try await client.updateSite(site.id, .init(retentionMonths: .some(nil)))
        changed = try #require(try await client.sites().first { $0.id == site.id })
        #expect(changed.retentionMonths == nil)
        _ = try await client.updateSite(site.id, .init(name: site.name, timezone: site.timezone, privacySignals: false, vitals: false))
    }

    @Test func shareLinksCanBeAddedRenamedAndRemoved() async throws {
        let site = try await site().id
        try await client.addShare(site: site, name: "For the client")
        var share = try #require(try await client.shares(site: site).first { $0.name == "For the client" })
        #expect(!share.path.isEmpty)
        try await client.renameShare(site: site, id: share.id, name: "For the board")
        share = try #require(try await client.shares(site: site).first { $0.id == share.id })
        #expect(share.name == "For the board")
        try await client.deleteShare(site: site, id: share.id)
        #expect(try await client.shares(site: site).allSatisfy { $0.id != share.id })
    }

    /// Tokens and the assistant belong to a signed-in owner or admin, so a manage token is turned away, by code.
    @Test func ownerOnlySettingsTurnAManageTokenAway() async throws {
        let site = try await site().id
        await #expect { try await client.createToken(name: "Phone test", site: site, scope: "read") } throws: { ($0 as? RunlightError)?.code == "token_manage_only" }
        await #expect { try await client.assistant() } throws: { ($0 as? RunlightError)?.code == "assistant_dashboard" }
    }

    /// Email reports are a site's own setting, so a manage token adds and removes them.
    @Test func reportRecipientsCanBeAddedAndRemoved() async throws {
        let site = try await site().id
        try await client.addReport(site: site, email: "phone-test@example.com", frequency: "weekly", lang: "en")
        let recipient = try #require(try await client.reports(site: site).recipients.first { $0.email == "phone-test@example.com" })
        try await client.deleteReport(site: site, id: recipient.id)
        #expect(try await client.reports(site: site).recipients.allSatisfy { $0.id != recipient.id })
    }

    @Test func theMailSettingsRead() async throws {
        let mail = try await client.mail()
        #expect(!mail.services.isEmpty)
        #expect(mail.services.allSatisfy { !$0.fields.isEmpty || $0.id == "none" })
    }
}
