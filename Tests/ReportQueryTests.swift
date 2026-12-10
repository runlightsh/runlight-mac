import Foundation
import Testing
@testable import Runlight

struct ReportQueryTests {
    @Test func aPeriodWithFiltersSendsOneFilterParameterEach() throws {
        let query = ReportQuery(span: .period("30d"), compare: "year", filters: [
            ReportFilter(dimension: "country", value: "US"),
            ReportFilter(dimension: "page", op: "contains", value: "/blog"),
        ])
        var parameters = query.parameters
        parameters["site"] = "a.com"
        let request = RunlightClient.urlRequest(.init(method: "GET", path: "/api/stats", query: parameters, repeated: query.filterItems),
                                                baseURL: URL(string: "https://x.test/rl/")!, token: nil)
        let url = try #require(request.url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(request.url?.path == "/rl/api/stats")
        #expect(items.filter { $0.name == "filter" }.map(\.value) == ["country:is:US", "page:contains:/blog"])
        #expect(items.first { $0.name == "period" }?.value == "30d")
        #expect(items.first { $0.name == "compare" }?.value == "year")
    }

    /// The install reads a bare + as a space, as every form parser does.
    @Test func aPlusInAFilterReachesTheInstallAsAPlus() throws {
        let query = ReportQuery(span: .period("7d"), filters: [ReportFilter(dimension: "page", op: "contains", value: "/c++ & a=b")])
        let request = RunlightClient.urlRequest(.init(method: "GET", path: "/api/stats", query: ["site": "a+b.com"], repeated: query.filterItems),
                                                baseURL: URL(string: "https://x.test")!, token: nil)
        let sent = try #require(request.url?.query(percentEncoded: true))
        #expect(sent == "site=a%2Bb.com&filter=page:contains:/c%2B%2B%20%26%20a%3Db")
    }

    @Test func datesReplaceThePeriod() {
        let query = ReportQuery(span: .dates(from: "2026-11-01", to: "2026-11-01"))
        #expect(query.parameters["period"] == nil)
        #expect(query.parameters["from"] == "2026-11-01")
        #expect(query.parameters["to"] == "2026-11-01")
        #expect(query.isOneDay)
        #expect(query.title == "2026-11-01")
        #expect(!ReportQuery(span: .period("7d")).isOneDay)
    }

    @Test func vitalsDecodeFromTheServersAnswer() throws {
        let json = #"{"measuring":true,"loads":10,"passed":{"measured":8,"passed":6},"metrics":{"lcp":{"n":10,"p50":1500,"p75":2080,"p90":2800,"good":0.8,"improve":0.15,"poor":0.05,"bins":[{"to":250,"n":0},{"n":3}],"series":{"p50":[1500,null],"p75":[2090,null],"p90":[2840,null]},"previous":2120}},"pages":[{"path":"/","loads":5,"lcp":1980}],"countries":[{"country":"US","loads":4,"cls":32}],"starts":[1764979200000,1765065600000]}"#
        let vitals = try JSONDecoder().decode(VitalsResponse.self, from: Data(json.utf8))
        #expect(vitals.passed?.share == 0.75)
        #expect(vitals.metrics?["lcp"]?.series?.p75 == [2090, nil])
        #expect(vitals.metrics?["lcp"]?.bins?.last?.to == nil)
        #expect(vitals.countries?.first?.cls == 32)
    }
}
