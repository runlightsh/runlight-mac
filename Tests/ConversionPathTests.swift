import Foundation
import Testing
@testable import Runlight

/// The conversions list and a path decode as Runlight sends them.
struct ConversionPathTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(type, from: Data(json.utf8))
    }

    @Test func listDecodes() throws {
        let list = try decode(ConversionsResponse.self, """
        {"site":"default","range":{"from":"2026-11-09","to":"2026-12-08","interval":"day","timezone":"America/Toronto"},"limit":50,
         "conversions":[{"session":"458edc91807189719ee53423","path":"/store/checkout","value":29,"source":"Google","channel":"Organic Search","country":"BR","device":"desktop","hour":1764514800000}]}
        """)
        #expect(list.limit == 50)
        #expect(list.range?.timezone == "America/Toronto")
        #expect(list.conversions.first?.value == 29)
        #expect(list.conversions.first?.hour == Date(timeIntervalSince1970: 1_764_514_800))
    }

    @Test func pathDecodes() throws {
        let path = try decode(ConversionPath.self, """
        {"site":"default","goal":{"id":"1ceb55aee5f640e2766bea6e","site":"default","name":"Purchase","kind":"event","match":"Purchase"},
         "day":"2026-11-29","hour":1764514800000,"limit":10,
         "visits":[{"session":"a","source":"","channel":"Direct","referrerHost":"","utmCampaign":"","country":"CA","device":"desktop","browser":"Chrome","skipped":0,"skippedAt":0,"after":0,
                    "steps":[{"kind":"page","value":"/","after":0}]},
                   {"session":"b","source":"Google","channel":"Organic Search","referrerHost":"google.com","utmCampaign":"","country":"CA","device":"desktop","browser":"Chrome","skipped":0,"skippedAt":0,"after":9036799,
                    "steps":[{"kind":"page","value":"/projects","after":9036799},{"kind":"event","value":"Purchase","conversion":true,"amount":29,"after":9036799}]}]}
        """)
        #expect(path.day == "2026-11-29")
        #expect(path.visits.count == 2)
        #expect(path.visits.last?.steps.last?.conversion == true)
        #expect(path.visits.last?.steps.last?.amount == 29)
    }
}
