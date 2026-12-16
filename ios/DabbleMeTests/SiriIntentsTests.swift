import Foundation
import Testing
@testable import DabbleMe

struct SiriIntentsTests {
    @Test func reflectRequestIsOnlyForItsEntryAndForAMinute() {
        let asked = Date(timeIntervalSince1970: 1_800_000_000)
        let request = ReflectRequest(entryID: 42, at: asked)
        #expect(request.isFresh(for: 42, now: asked.addingTimeInterval(5)))
        #expect(!request.isFresh(for: 7, now: asked.addingTimeInterval(5)))
        #expect(!request.isFresh(for: 42, now: asked.addingTimeInterval(61)))
    }

    @Test func entitySharesItsDateThenItsText() {
        let entity = JournalEntryEntity(id: 1, date: "2026-07-04", text: "Great day at the lake.")
        #expect(entity.sharedText.hasSuffix("\n\nGreat day at the lake."))
        #expect(entity.dateLine.contains("2026"))
    }

    @Test func addedWordsBecomeParagraphs() {
        let blocks = RichText.blocks(from: NSAttributedString(string: "Great day at the lake."))
        #expect(blocks.count == 1)
        #expect(blocks.first?.type == .paragraph)
    }
}
