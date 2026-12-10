import Foundation
import Testing
@testable import Runlight

/// The iPhone app reads a Plausible export itself, as the dashboard does in the browser, so it's checked against
/// Runlight: the attribution against the conformance cases every port passes, and the whole export against what
/// the dashboard's own reader made of the same files (Tests/Fixtures/plausible-expected.json).
struct ImportTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let fixtures = root.appending(path: "Tests/Fixtures")

    func sources() throws -> SourceTable {
        try SourceTable(json: Data(contentsOf: Self.root.appending(path: "Phone/Resources/sources.json")))
    }

    @Test func everyConformanceVisitIsAttributedAsRunlightDoes() throws {
        struct Case: Decodable {
            struct Expected: Decodable, Equatable {
                let referrerHost: String
                let referrerPath: String
                let source: String
                let channel: String
            }
            let url: String
            let referrer: String
            let `internal`: [String]
            let attribution: Expected
        }
        struct File: Decodable { let visits: [Case] }
        let table = try sources()
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: Self.fixtures.appending(path: "attribution.json")))
        #expect(file.visits.count > 10)
        for visit in file.visits {
            let seen = table.attribute(SourceTable.page(visit.url), referrer: visit.referrer, siteHosts: visit.internal)
            #expect(seen.channel == visit.attribution.channel, "\(visit.url) from \(visit.referrer)")
            #expect(seen.source == visit.attribution.source, "\(visit.url) from \(visit.referrer)")
            #expect(seen.referrerHost == visit.attribution.referrerHost, "\(visit.url) from \(visit.referrer)")
        }
    }

    @Test func aPlausibleZipReadsAsTheDashboardReadsIt() throws {
        struct Expected: Decodable {
            let rows: [ImportedRow]
            let tables: [String]
            let from: String
            let to: String
            let days: Int
            let batches: [Int]
        }
        let files = try Unzip.textFiles(Data(contentsOf: Self.fixtures.appending(path: "plausible.zip")))
        #expect(files.count == 11)
        let read = PlausibleExport.read(files, hostnames: ["example.com", "www.example.com"], sources: try sources())
        let expected = try JSONDecoder().decode(Expected.self, from: Data(contentsOf: Self.fixtures.appending(path: "plausible-expected.json")))
        #expect(read.tables == expected.tables)
        #expect((read.from, read.to, read.days) == (expected.from, expected.to, expected.days))
        #expect(Set(read.rows) == Set(expected.rows))
        let missing = Set(expected.rows).subtracting(read.rows)
        let extra = Set(read.rows).subtracting(expected.rows)
        #expect(missing.isEmpty, "missing \(missing)")
        #expect(extra.isEmpty, "extra \(extra)")
        #expect(PlausibleExport.batches(read.rows).map(\.count) == expected.batches)
        #expect(PlausibleExport.batches(read.rows, size: 20).allSatisfy { batch in Set(batch.map(\.day)).count >= 1 })
    }

    @Test func internationalNamesBecomePunycodeAsBrowsersWriteThem() {
        #expect(WebURL.punycode("bücher") == "bcher-kva")
        #expect(WebURL.punycode("münchen") == "mnchen-3ya")
        #expect(WebURL.punycode("日本語") == "wgv71a119e")
        #expect(WebURL.parse("https://Bücher.example/x")?.host == "xn--bcher-kva.example")
        #expect(WebURL.parse("  https:google.com  ")?.host == "google.com")
        #expect(WebURL.parse("https://user:pass@www.reddit.com:443/r")?.host == "www.reddit.com")
        #expect(WebURL.parse("https://") == nil)
        #expect(WebURL.parse("not a url") == nil)
    }

    /// A referrer anyone can send: a label so long its Punycode count overflows is turned away, not a crash.
    @Test func aHostTooLongToEncodeIsTurnedAway() {
        let label = String(repeating: "é", count: 4100) + "\u{10FFFF}"
        #expect(WebURL.punycode(label) == nil)
        #expect(WebURL.parse("https://\(label).example/") == nil)
    }

    @Test func theCSVReaderKeepsQuotedCommasAndNewlines() {
        let rows = CSV.rows("\u{FEFF}Name,URL\r\n\"Sale, winter\",\"https://a.test/?a=1\"\r\n\"Two\nlines\",\"say \"\"hi\"\"\"\n\n")
        #expect(rows == [["name": "Sale, winter", "url": "https://a.test/?a=1"], ["name": "Two\nlines", "url": "say \"hi\""]])
    }

    @Test func somethingThatIsNotAZipIsTurnedAway() {
        #expect(throws: Unzip.Failure.self) { try Unzip.textFiles(Data("date,visitors\n".utf8)) }
    }

    /// A ZIP that unpacks past the limit is turned away before it is unpacked, however small it is.
    @Test func aZipThatUnpacksTooBigIsTurnedAway() throws {
        let zip = try Data(contentsOf: Self.fixtures.appending(path: "plausible.zip"))
        #expect(throws: Unzip.Failure.tooBig) { try Unzip.textFiles(zip, limit: 100) }
        #expect(try !Unzip.textFiles(zip).isEmpty)
    }

    @Test func theCSVReaderKeepsALoneCarriageReturnAndAQuoteAtTheEnd() {
        #expect(CSV.rows("a,b\rx,\"y\"") == [["a": "x", "b": "y"]])
        #expect(CSV.rows("a\n\"open") == [["a": "open"]])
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
