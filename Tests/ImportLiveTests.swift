import Foundation
import Testing
@testable import Runlight

/// Imports against a throwaway install, only when asked, with a token that may make changes:
///   TEST_RUNNER_RUNLIGHT_WRITE_URL=http://127.0.0.1:4391 TEST_RUNNER_RUNLIGHT_WRITE_TOKEN=rl_... xcodebuild test ...
/// Never point it at a real install: it adds and removes history.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_TOKEN"] != nil), .serialized)
struct ImportLiveTests {
    let client = RunlightClient(
        baseURL: URL(string: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_URL"] ?? "http://127.0.0.1:4391")!,
        token: ProcessInfo.processInfo.environment["RUNLIGHT_WRITE_TOKEN"] ?? ""
    )

    func site() async throws -> Site {
        try #require(try await client.sites().last)
    }

    @Test func aPlausibleExportCanBeSentReviewedKeptAndDeleted() async throws {
        let site = try await site()
        let files = try Unzip.textFiles(Data(contentsOf: ImportTests.fixtures.appending(path: "plausible.zip")))
        let sources = try SourceTable(json: Data(contentsOf: ImportTests.root.appending(path: "Phone/Resources/sources.json")))
        let read = PlausibleExport.read(files, hostnames: site.hostnames, sources: sources)
        let started = try await client.startImport(site: site.id, source: "plausible")
        #expect(started.state == "review")
        for batch in PlausibleExport.batches(read.rows) { try await client.importRows(site: site.id, id: started.id, rows: batch) }
        var detail = try await client.importDetail(site: site.id, id: started.id)
        #expect(detail.summary.days == 2)
        #expect(detail.summary.visitors == 200)
        #expect(detail.months.map(\.month) == ["2026-11"])
        try await client.keepImport(site: site.id, id: started.id)
        detail = try await client.importDetail(site: site.id, id: started.id)
        #expect(detail.summary.state == "kept")
        try await client.deleteImport(site: site.id, id: started.id)
        #expect(try await client.imports(site: site.id).allSatisfy { $0.id != started.id })
    }

    @Test func aCSVOfVisitsGoesUpInBatches() async throws {
        let site = try await site()
        let host = site.hostnames.first ?? "example.com"
        let text = "time,path,referrer,visitor\n2024-03-01 10:00:00,/,https://www.google.com/,a\n2024-03-01 10:01:00,/pricing,,a\n2024-03-02T09:00:00Z,/,https://news.ycombinator.com/,b\n"
        let rows = CSV.rows(text)
        let format = try #require(CSVVisits.format(Array(rows[0].keys)))
        #expect(format == .runlight)
        let batches = try #require(CSVVisits.batches(rows, format))
        #expect(batches.map(\.count) == [3])
        let step = try await client.importCSVVisits(site: site.id, rows: batches[0], secret: nil)
        #expect(step.pageviews + step.skipped == 3, "on \(host)")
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

    @Test func rowTimesReadEveryWayTheyAreWritten() throws {
        func time(_ text: String) -> Double? { CSVVisits.time(["time": text], .runlight)?.timeIntervalSince1970 }
        #expect(time("2024-05-01 12:34:56") == 1_714_566_896)
        #expect(time("2024-05-01T12:34:56.5Z") == 1_714_566_896.5)
        #expect(time("2024-05-01T12:34:56+02:00") == 1_714_559_696)
        #expect(time("2024-05-01T12:34:56+0200") == 1_714_559_696)
        #expect(time("2024-05-01") == 1_714_521_600)
        #expect(time("1714566896") == 1_714_566_896)
        #expect(time("1714566896000") == 1_714_566_896)
        #expect(time("20240501") == nil)
        #expect(time("yesterday") == nil)
    }
}
