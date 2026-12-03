import Testing
import UIKit
@testable import DabbleMe

struct MacTextSizeTests {
    @Test func boostsTwoSizesFromTheDefault() {
        #expect(MacTextSize.boosted(.large) == .extraExtraLarge)
        #expect(MacTextSize.boosted(.small) == .large)
    }

    @Test func stopsAtTheLargestSize() {
        #expect(MacTextSize.boosted(.accessibilityExtraExtraLarge) == .accessibilityExtraExtraExtraLarge)
        #expect(MacTextSize.boosted(.accessibilityExtraExtraExtraLarge) == .accessibilityExtraExtraExtraLarge)
    }

    @Test func treatsAnUnknownSizeAsTheDefault() {
        #expect(MacTextSize.boosted(.unspecified) == .extraExtraLarge)
    }

    @Test func coversEverySize() {
        #expect(MacTextSize.categories.count == 12)
    }
}
