import Foundation
import Testing
@testable import Runlight

/// Adds, changes, and removes a goal, a funnel, and a link on a throwaway install, only when asked, with a token
/// that may make changes:
///   TEST_RUNNER_RUNLIGHT_WRITE_URL=http://127.0.0.1:4391 TEST_RUNNER_RUNLIGHT_WRITE_TOKEN=rl_... xcodebuild test ...
/// Never point it at a real install: it leaves nothing behind, but it does write.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_TOKEN"] != nil), .serialized)
struct WriteLiveTests {
    let client = RunlightClient(
        baseURL: URL(string: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_URL"] ?? "http://127.0.0.1:4391")!,
        token: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_TOKEN"] ?? ""
    )

    func site() async throws -> String {
        try #require(try await client.sites().first?.id)
    }

    @Test func aGoalCanBeAddedChangedAndRemoved() async throws {
        let site = try await site()
        var input = GoalInput()
        input.name = "Phone test goal"
        input.kind = "page"
        input.match = "/thanks"
        input.valueMode = "fixed"
        input.value = 25
        input.currency = "CAD"
        try await client.saveGoal(site: site, id: nil, input)
        var goal = try #require(try await client.goalDefinitions(site: site).first { $0.name == "Phone test goal" })
        #expect(goal.kind == .page)
        #expect(goal.fixedValue == 25)
        #expect(goal.currency == "CAD")

        input.name = "Phone test goal, changed"
        input.kind = "click"
        input.clickBy = "link"
        input.match = "/pricing"
        input.valueMode = "none"
        input.value = nil
        try await client.saveGoal(site: site, id: goal.id, input)
        goal = try #require(try await client.goalDefinitions(site: site).first { $0.id == goal.id })
        #expect(goal.name == "Phone test goal, changed")
        #expect(goal.kind == .click)
        #expect(goal.clickBy == "link")

        try await client.deleteGoal(site: site, id: goal.id)
        #expect(try await client.goalDefinitions(site: site).allSatisfy { $0.id != goal.id })
    }

    @Test func aFunnelCanBeAddedChangedAndRemoved() async throws {
        let site = try await site()
        var input = FunnelInput()
        input.name = "Phone test funnel"
        input.steps = [.init(kind: "page", match: "/"), .init(kind: "page", match: "/pricing"), .init(kind: "event", match: "Signup")]
        try await client.saveFunnel(site: site, id: nil, input)
        let query = ReportQuery(span: .period("30d"))
        var funnel = try #require(try await client.funnels(site: site, query: query).funnels.first { $0.name == "Phone test funnel" })
        #expect(funnel.steps.map(\.match) == ["/", "/pricing", "Signup"])
        #expect(funnel.steps.last?.kind == "event")

        input.steps.removeFirst()
        input.name = "Phone test funnel, changed"
        try await client.saveFunnel(site: site, id: funnel.id, input)
        funnel = try #require(try await client.funnels(site: site, query: query).funnels.first { $0.id == funnel.id })
        #expect(funnel.name == "Phone test funnel, changed")
        #expect(funnel.steps.count == 2)

        try await client.deleteFunnel(site: site, id: funnel.id)
        #expect(try await client.funnels(site: site, query: query).funnels.allSatisfy { $0.id != funnel.id })
    }

    @Test func aLinkCanBeAddedChangedAndRemovedWithARandomSlug() async throws {
        let site = try await site()
        var input = LinkInput()
        input.url = "https://example.com/phone-test"
        input.name = "Phone test link"
        try await client.saveLink(site: site, id: nil, input)
        let query = ReportQuery(span: .period("30d"))
        var link = try #require(try await client.links(site: site, query: query).links.first { $0.name == "Phone test link" })
        #expect(!link.slug.isEmpty)
        #expect(link.url == "https://example.com/phone-test")

        input = LinkInput(link)
        input.slug = "phone-test-\(Int.random(in: 1000...9999))"
        input.url = "https://example.com/changed"
        try await client.saveLink(site: site, id: link.id, input)
        link = try #require(try await client.links(site: site, query: query).links.first { $0.id == link.id })
        #expect(link.slug == input.slug)
        #expect(link.url == "https://example.com/changed")

        try await client.deleteLink(site: site, id: link.id)
        #expect(try await client.links(site: site, query: query).links.allSatisfy { $0.id != link.id })
    }

    @Test func aBrokenGoalComesBackAsTheInstallsOwnMessage() async throws {
        let site = try await site()
        var input = GoalInput()
        input.name = ""
        input.match = ""
        await #expect(throws: RunlightError.self) { try await client.saveGoal(site: site, id: nil, input) }
    }
}
