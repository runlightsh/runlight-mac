import Foundation
import Testing
@testable import Runlight

/// Everything an owner's app can do, against a throwaway install made by `DEMO_SCOPE=account` scripts/demo/serve.mts,
/// only when asked, with the app sign-in and the owner's password it prints:
///   TEST_RUNNER_RUNLIGHT_OWNER_URL=http://127.0.0.1:4391 TEST_RUNNER_RUNLIGHT_OWNER_TOKEN=rl_... \
///   TEST_RUNNER_RUNLIGHT_OWNER_PASSWORD="..." xcodebuild test ...
/// Never point it at a real install: it changes the password and signs everything out at the end.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["RUNLIGHT_OWNER_TOKEN"] != nil), .serialized)
struct OwnerLiveTests {
    let client = RunlightClient(
        baseURL: URL(string: ProcessInfo.processInfo.environment["RUNLIGHT_OWNER_URL"] ?? "http://127.0.0.1:4391")!,
        token: ProcessInfo.processInfo.environment["RUNLIGHT_OWNER_TOKEN"] ?? ""
    )
    let password = ProcessInfo.processInfo.environment["RUNLIGHT_OWNER_PASSWORD"] ?? ""

    @Test func theAppNeverKeepsOrSendsCookies() {
        let configuration = RunlightClient.cookieless.configuration
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.httpCookieAcceptPolicy == .never)
        #expect(client.session === RunlightClient.cookieless)
    }

    func site() async throws -> Site {
        try #require(try await client.sites().last)
    }

    @Test func aPlausibleExportCanBeSentReviewedKeptAndDeleted() async throws {
        let site = try await site()
        let files = try Unzip.textFiles(Data(contentsOf: ImportTests.fixtures.appending(path: "plausible.zip")))
        let sources = try SourceTable(json: Data(contentsOf: ImportTests.root.appending(path: "Phone/Resources/sources.json")))
        var read = PlausibleExport.read(files, hostnames: site.hostnames, sources: sources)
        // Runlight keeps imported days only from before its own first visit, so these move well before the demo's.
        read.rows = read.rows.map { var row = $0; row.day = row.day.replacingOccurrences(of: "2026-11", with: "2020-01"); return row }
        let started = try await client.startImport(site: site.id, source: "plausible")
        #expect(started.state == "review")
        var added = 0
        for batch in PlausibleExport.batches(read.rows) { added += try await client.importRows(site: site.id, id: started.id, rows: batch).added }
        #expect(added == 2)
        var detail = try await client.importDetail(site: site.id, id: started.id)
        #expect(detail.summary.days == 2)
        #expect(detail.summary.visitors == 200)
        #expect(detail.months.map(\.month) == ["2020-01"])
        try await client.keepImport(site: site.id, id: started.id)
        detail = try await client.importDetail(site: site.id, id: started.id)
        #expect(detail.summary.state == "kept")
        try await client.deleteImport(site: site.id, id: started.id)
        #expect(try await client.imports(site: site.id).allSatisfy { $0.id != started.id })
    }

    @Test func aCSVOfVisitsGoesUp() async throws {
        let site = try await site()
        let rows = CSV.rows("time,path,referrer,visitor\n2024-03-01 10:00:00,/,https://www.google.com/,a\n2024-03-01 10:01:00,/pricing,,a\n2024-03-02T09:00:00Z,/,https://news.ycombinator.com/,b\n")
        let format = try #require(CSVVisits.format(Array(rows[0].keys)))
        let batches = try #require(CSVVisits.batches(rows, format))
        let step = try await client.importCSVVisits(site: site.id, rows: batches[0], secret: nil)
        #expect(step.pageviews + step.skipped == 3)
    }

    @Test func aCSVOfLinksComesInWithItsFailuresNamed() async throws {
        let site = try await site().id
        let rows = CSV.rows("name,url,slug\nSpring sale,https://example.com/spring,spring-\(Int.random(in: 1000...9999))\nBroken,not a url,\n")
        let result = try await client.importLinks(site: site, rows: rows)
        #expect(result.created == 1)
        #expect(result.failed.map(\.row) == [2])
        let made = try #require(try await client.links(site: site, query: ReportQuery(span: .period("30d"))).links.first { $0.name == "Spring sale" })
        try await client.deleteLink(site: site, id: made.id)
    }

    @Test func tokensCanBeMadeAndDeleted() async throws {
        let site = try await site().id
        let secret = try await client.createToken(name: "Phone test", site: site, scope: "read")
        #expect(secret.hasPrefix("rl_"))
        let token = try #require(try await client.tokens().first { $0.name == "Phone test" })
        #expect(secret.hasSuffix(token.hint))
        try await client.deleteAPIToken(id: token.id)
        #expect(try await client.tokens().allSatisfy { $0.id != token.id })
    }

    @Test func emailReportsCanBeAddedAndRemoved() async throws {
        let site = try await site().id
        try await client.addReport(site: site, email: "phone-test@example.com", frequency: "monthly", lang: "fr")
        let recipient = try #require(try await client.reports(site: site).recipients.first { $0.email == "phone-test@example.com" })
        #expect(recipient.frequency == "monthly")
        try await client.deleteReport(site: site, id: recipient.id)
        #expect(try await client.reports(site: site).recipients.allSatisfy { $0.id != recipient.id })
    }

    @Test func linkDomainsCanBeAddedCheckedAndRemoved() async throws {
        let site = try await site().id
        // A public name that isn't set up anywhere, so its check fails and says where to point it.
        let domain = "go.runlight-phone-test-\(Int.random(in: 1000...9999)).com"
        try await client.addLinkDomain(site: site, domain: domain)
        #expect(try await client.linkDomains(site: site).contains(domain))
        let check = try await client.checkLinkDomain(site: site, domain: domain)
        #expect(!check.working)
        #expect(!check.reason.isEmpty)
        try await client.removeLinkDomain(site: site, domain: domain)
        #expect(try await client.linkDomains(site: site).contains(domain) == false)
    }

    @Test func peopleCanBeInvitedAndTheInviteSentAgainAndCancelled() async throws {
        let site = try await site().id
        let sent = try await client.invite(email: "new-person@example.com", role: "viewer", site: site)
        #expect(sent.link.contains("code="))
        var people = try await client.people()
        #expect(people.people.contains { $0.role == "owner" })
        let invite = try #require(people.invites?.first { $0.email == "new-person@example.com" })
        let again = try await client.resendInvite(id: invite.id)
        #expect(again.link != sent.link)
        // Sent again, it's a new invite whose link stops the old one.
        try await client.cancelInvite(id: again.invite.id)
        people = try await client.people()
        #expect((people.invites ?? []).allSatisfy { $0.email != "new-person@example.com" })
    }

    @Test func theAssistantAndMailSettingsRead() async throws {
        let assistant = try await client.assistant()
        #expect(!(assistant.providers ?? []).isEmpty)
        #expect(assistant.configured == false)
        let mail = try await client.mail()
        #expect(!mail.services.isEmpty)
    }

    @Test func aSiteCanBeAddedAndDeletedWithThePassword() async throws {
        let added = try await client.addSite(name: "Phone test site", hostnames: "phone-test.example, www.phone-test.example", timezone: "Europe/Paris")
        // Runlight counts www. as the same domain, so it keeps one.
        #expect(added.hostnames == ["phone-test.example"])
        await #expect { try await client.deleteSite(added.id, password: "not it") } throws: { ($0 as? RunlightError)?.status == 400 || ($0 as? RunlightError)?.status == 403 }
        try await client.deleteSite(added.id, password: password)
        #expect(try await client.sites().allSatisfy { $0.id != added.id })
    }

    @Test func twoFactorCanBeStartedAndTheAccountRead() async throws {
        let account = try await client.account()
        #expect(account.role == "owner")
        #expect(account.twoFactor != true)
        let started = try await client.startTwoFactor(password: password)
        #expect(started.uri.hasPrefix("otpauth://totp/"))
        #expect(started.uri.contains(started.secret))
        await #expect(throws: RunlightError.self) { try await client.confirmTwoFactor(code: "000000") }
    }

    /// Accepts an invite on the install's invite page, as the person would in a browser.
    func accept(_ sent: InviteSent) async throws {
        let link = try #require(URL(string: sent.link))
        let code = try #require(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value)
        var request = URLRequest(url: client.baseURL.appending(path: "invite"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(client.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")), forHTTPHeaderField: "Origin")
        var form = URLComponents()
        form.queryItems = [.init(name: "code", value: code), .init(name: "password", value: "a long joining password"), .init(name: "again", value: "a long joining password")]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        // A browser of its own, so the new person's sign-in cookie never meets the app's calls.
        let browser = URLSession(configuration: .ephemeral)
        let (_, response) = try await browser.data(for: request)
        #expect((response as? HTTPURLResponse).map { $0.statusCode < 400 } == true)
    }

    @Test func someoneWhoJoinedCanChangeRoleAndBeRemoved() async throws {
        let site = try await site().id
        try await accept(try await client.invite(email: "member@example.com", role: "member", site: site))
        var person = try #require(try await client.people().people.first { $0.email == "member@example.com" })
        #expect(person.role == "member")
        #expect(person.site == site)
        try await client.setRole(person: person.id, role: "viewer")
        person = try #require(try await client.people().people.first { $0.id == person.id })
        #expect(person.role == "viewer")
        // Turning off two-factor for someone without it changes nothing; the app offers it only to those with it on.
        try await client.resetTwoFactor(person: person.id, password: password)
        try await client.removePerson(id: person.id)
        #expect(try await client.people().people.allSatisfy { $0.id != person.id })
    }

    /// Second to last: the owner hands the install to an admin of every site and becomes an admin.
    @Test func theOwnerCanHandTheInstallOver() async throws {
        try await accept(try await client.invite(email: "next-owner@example.com", role: "admin", site: nil))
        let next = try #require(try await client.people().people.first { $0.email == "next-owner@example.com" })
        await #expect { try await client.handOver(to: next.id, password: "not it") } throws: { ($0 as? RunlightError)?.status == 400 || ($0 as? RunlightError)?.status == 403 }
        try await client.handOver(to: next.id, password: password)
        let people = try await client.people().people
        #expect(people.first { $0.id == next.id }?.role == "owner")
        #expect(people.first { $0.email == "owner@example.com" }?.role == "admin")
        #expect(try await client.tokenInfo().role == "admin")
    }

    /// Last, since it ends every sign-in, this app's too, as the account screen says.
    @Test func signingOutEverywhereEndsThisAppsSignInToo() async throws {
        try await client.signOutEverywhere()
        await #expect { try await client.tokenInfo() } throws: { ($0 as? RunlightError)?.isTokenRejected == true }
    }
}
