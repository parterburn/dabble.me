import Foundation
import Testing
@testable import DabbleMe

/// The website's made-up entries (spec/fixtures/crisis_examples.json), read the same way here.
struct CrisisSupportTests {
    private struct Examples: Decodable { let shows: [String], quiet: [String] }
    private final class Here {}

    private var examples: Examples {
        get throws {
            let url = try #require(Bundle(for: Here.self).url(forResource: "crisis_examples", withExtension: "json"))
            return try JSONDecoder().decode(Examples.self, from: Data(contentsOf: url))
        }
    }

    @Test func showsForWordsThatSuggestDanger() throws {
        for entry in try examples.shows { #expect(CrisisSupport.isSuggested(by: entry), "\(entry)") }
    }

    @Test func staysQuietOnOrdinaryDays() throws {
        for entry in try examples.quiet { #expect(!CrisisSupport.isSuggested(by: entry), "\(entry)") }
    }

    @Test func eachCountryHasItsOwnLine() {
        let calls = ["US": "988", "PR": "988", "CA": "988", "GB": "116 123", "IE": "116 123", "AU": "13 11 14", "NZ": "1737"]
        for (region, number) in calls { #expect(CrisisSupport.helpline(in: region)?.call == number) }
        #expect(CrisisSupport.helpline(in: "CA")?.chat == nil)
        #expect(CrisisSupport.helpline(in: "JP") == nil)
        #expect(CrisisSupport.helpline(in: nil) == nil)
    }
}
