import XCTest

/// The server the UI tests run against: the local one, or TEST_RUNNER_DABBLE_SERVER when
/// something else on the Mac has taken port 3000 on localhost (this Mac's own address reaches it).
let testServer = ProcessInfo.processInfo.environment["DABBLE_SERVER"] ?? "http://localhost:3000"

extension XCUIApplication {
    /// The Journal's view that's showing ("Journal", "Photos", "Songs" or "Stats"), by its
    /// selected pill: the Journal has no title bar to name it.
    func journalShowing(_ mode: String) -> XCUIElement {
        let pill = mode == "Journal" ? "Entries" : mode
        return buttons.matching(NSPredicate(format: "identifier == %@ AND selected == true", "JournalMode-\(pill)")).firstMatch
    }

    /// The month whose band is under the Journal's pills, or under the clock while they're away.
    var pinnedMonth: XCUIElement {
        let months = buttons.matching(NSPredicate(format: "label MATCHES %@", "[A-Z][a-z]+ [0-9]{4}"))
        let top = months.allElementsBoundByIndex.filter { $0.frame.minY > 40 }.min { $0.frame.minY < $1.frame.minY }
        return top ?? months.firstMatch
    }

    /// An entry's preview (a row or a day held): its date, at the top of it. A tap on the
    /// preview opens the entry.
    var entryPreview: XCUIElement { staticTexts["EntryPreviewDate"].firstMatch }

    /// Taps the preview that's up, which opens its entry: just above its menu where it has
    /// one (a Journal row's), otherwise the middle of the screen, which it covers. (Not by its
    /// own frame: iOS reports a held preview's off the screen.)
    func tapEntryPreview() {
        let menu = buttons.matching(NSPredicate(format: "label IN %@", ["Reflection", "Edit", "More"])).allElementsBoundByIndex
        if let top = menu.map(\.frame.minY).min() {
            coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: top - 150)).tap()
        } else {
            coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        }
    }

    /// Stats, moved up a little: its grid starts under the years and the tiles, partly behind the
    /// tab bar.
    func raiseStats() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
            .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        sleep(1)
    }

    /// The button for a year at the top of Stats (nil: All years), only while it's the one picked.
    func statsYearPicked(_ year: Int?) -> XCUIElement {
        buttons.matching(NSPredicate(format: "identifier == %@ AND selected == true", "StatsYear-\(year.map(String.init) ?? "All")")).firstMatch
    }

    /// Stats opens on all the years: turns it to one, with its button at the top.
    func pickStatsYear(_ year: Int) {
        let button = buttons["StatsYear-\(year)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(year) is among the years")
        guard !button.isSelected else { return }
        button.tap()
        XCTAssertTrue(statsYearPicked(year).waitForExistence(timeout: 5), "Stats turns to \(year)")
    }

    /// One of Stats' tiles, by what it counts ("Words", "Photos"…): a button, or plain text when
    /// there's nowhere for it to go.
    func statTile(_ label: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@ AND label MATCHES %@", label, "^[0-9].*")).firstMatch
    }
}

extension XCUIElement {
    /// Taps a timeline row on its text, near the top: a tap on its photo opens the photo instead.
    /// Below the sticky month header, which covers a row scrolled up to the top of the list.
    func tapRowText() {
        let y = min(max(6, 150 - frame.minY), max(frame.height - 6, 6))
        coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.width * 0.6, dy: y)).tap()
    }

    /// Swipes a timeline row near its top, which is on screen even when a tall row isn't all in
    /// view (a swipe at its middle can land off screen).
    func swipeRow(left: Bool) {
        let start = coordinate(withNormalizedOffset: CGVector(dx: left ? 0.85 : 0.15, dy: 0.05))
        start.press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: left ? 0.15 : 0.85, dy: 0.05)))
    }
}

extension XCUIApplication {
    /// Scrolls the current list until `element` is on screen (rows are tall, with big photos).
    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 10) {
        _ = element.waitForExistence(timeout: 5)
        var swipes = 0
        // On screen, and in the upper half: near the tab bar, taps and swipes on it aren't reliable.
        let half = windows.firstMatch.frame.height / 2
        while !(element.exists && element.isHittable && element.frame.minY < half), swipes < maxSwipes {
            collectionViews.firstMatch.swipeUp(velocity: .slow)
            swipes += 1
        }
    }

    /// Edits the entry that's open: the pencil on today's, Edit under the three dots on any other.
    func editOpenEntry() {
        _ = buttons["Entry Actions"].waitForExistence(timeout: 10)
        if buttons["Edit Entry"].exists { buttons["Edit Entry"].tap(); return }
        buttons["Entry Actions"].tap()
        _ = buttons["Edit"].waitForExistence(timeout: 5)
        buttons["Edit"].tap()
    }

    /// Opens a timeline entry: scrolls to it, then taps its text (a long one expands first).
    func openTimelineEntry(_ row: XCUIElement) {
        scrollTo(row)
        row.tapRowText()
        // A long entry expands on the first tap and moves; find it again before tapping to open.
        for _ in 0..<2 where !buttons["Entry Actions"].waitForExistence(timeout: 3) {
            scrollTo(row)
            row.tapRowText()
        }
    }
}
