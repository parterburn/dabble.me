import XCTest

/// App Store screenshots from the demo account (`rails ios:demo_account`; never a real journal).
/// Run on the iPhone 18 Pro (6.3") and iPad Pro 13" simulators, and the iPhone Duo open and closed, with TEST_RUNNER_DABBLE_TOKEN and
/// TEST_RUNNER_DABBLE_SCREENSHOT_DIR set; skipped otherwise, so regular test runs don't need it.
final class ScreenshotTests: XCTestCase {
    func testAppStoreScreenshots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["DABBLE_SCREENSHOT_DIR"], let token = env["DABBLE_TOKEN"] else {
            throw XCTSkip("Screenshots are opt-in: set TEST_RUNNER_DABBLE_SCREENSHOT_DIR and TEST_RUNNER_DABBLE_TOKEN")
        }
        let photos = ["1426604966848-d7adac402bff", "1442512595331-e89e73853f31"]
            .map { "https://images.unsplash.com/photo-\($0)?w=2400&h=1800&fit=crop&fm=jpg&q=80" }.joined(separator: ",")

        // Today's Rewind card (Nov to Jan) is seasonal and the screenshots are year-round: as if
        // it had been swiped away.
        let now = Calendar.current.dateComponents([.year, .month], from: Date())
        let rewindYear = now.month == 1 ? now.year! - 1 : now.year!

        let app = XCUIApplication()
        app.launchArguments = ["-DabbleDebugAccessToken", token, "-DabbleServerOverride", testServer,
                               "-today.rewindTapped", "\(rewindYear)",
                               "-DabbleDebugComposePhotoURLs", photos, "-entryTextSize", "2",
                               "-DabbleDebugCalendar", "2", // two of a made-up day's events, for the lightbulb row (all of them don't fit)
                               "-DabbleDebugDictation", "YES", // the simulator has no SpeechTranscriber, so the bar's mic would hide
                               "-stats.heatmapZoom", "13"] // Stats' grid at its own size, whatever a test pinched it to
        app.launch()

        // iPhone has a bottom tab bar; iPad shows tabs at the top as plain buttons.
        func tab(_ name: String) -> XCUIElement {
            let bar = app.tabBars.buttons[name]
            return bar.exists ? bar : app.buttons.matching(identifier: name).firstMatch
        }

        func shot(_ name: String) {
            sleep(2) // let images finish loading
            // iPhone Duo: XCUIScreen gives the outer screen, dark while it's open, and the inner one
            // comes back black. With TEST_RUNNER_DABBLE_SCREENSHOT_DISPLAY set, a script on the Mac
            // takes the shot instead (`simctl io <device> screenshot --display=<n>`): this leaves a
            // `<name>.request` file in the folder and waits for the script to remove it.
            if env["DABBLE_SCREENSHOT_DISPLAY"] != nil {
                let request = URL(fileURLWithPath: "\(dir)/\(name).request")
                try? Data().write(to: request)
                for _ in 0..<60 where FileManager.default.fileExists(atPath: request.path) { usleep(500_000) }
                XCTAssertFalse(FileManager.default.fileExists(atPath: request.path), "No one took \(name)")
                return
            }
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }

        // Opens a timeline entry. On a short screen (iPhone Duo, either way up) the phone's way
        // scrolls a tall row's text off the top and taps its photo: move the list by a set amount
        // instead, then tap the text. `measured` does the same on a taller one, for a row whose
        // photo a tap would land on there too.
        func openEntry(_ row: XCUIElement, text: String, measured: Bool = false) {
            guard measured || app.windows.firstMatch.frame.height < 700 else { return app.openTimelineEntry(row) }
            _ = row.waitForExistence(timeout: 5)
            let label = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            for _ in 0..<12 where !(label.exists && label.isHittable && label.frame.minY > 90 && label.frame.minY < 300) {
                // Not loaded yet: further down, a swipe away (the list's lazy).
                if !label.exists { app.collectionViews.firstMatch.swipeUp(velocity: .slow); continue }
                let up = label.frame.minY > 300
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: up ? 0.75 : 0.35))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: up ? -200 : 120)),
                            withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            // A long entry unfolds on the first tap and opens on the next. (Beside the pane, the
            // first opens it, in place of the one there.)
            label.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap()
            for _ in 0..<2 where !app.buttons["Entry Actions"].waitForExistence(timeout: 3) {
                label.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)).tap()
            }
        }

        // Back from an entry. (By its label: on iPhone Duo closed it sits in the side rail, and
        // the bar's first button is the three dots.)
        func back() {
            let button = app.buttons["Back"].firstMatch
            (button.exists ? button : app.navigationBars.buttons.element(boundBy: 0)).tap()
        }

        // 1. Today: prompt, write button, On This Day, and the last five days as dots.
        XCTAssertTrue(app.staticTexts["On This Day"].waitForExistence(timeout: 20))
        sleep(3) // the dots come in a moment after Today
        // A wide screen (iPhone Duo open, iPad) opens entries in a pane beside the list, not over it.
        let wide = app.staticTexts["No entry open"].exists
        shot("01-today")

        // 4. (Taken here, from Today.) A past entry with the same day in other years under it.
        let memory = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bruges! Wandered")).firstMatch
        XCTAssertTrue(memory.waitForExistence(timeout: 10))
        openEntry(memory, text: "Bruges! Wandered", measured: !wide)
        XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["On This Day"].waitForExistence(timeout: 10))
        // Up a little, so the last of the other years sits clear of the floating buttons.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: wide ? 0.75 : 0.5, dy: 0.6))
        if app.windows.firstMatch.frame.height < 700 {
            // A short screen (iPhone Duo's): the other years start below the photo, a swipe up.
            // (Not swipeUp(): from that low, it brings up the home indicator, which then stays.)
            // (The Duo open reports the app's frame turned on its side, so its coordinates miss:
            // there, the scroll view's own.)
            let window = app.windows.firstMatch.frame
            let base: XCUIElement = app.frame.width == window.width ? app : app.scrollViews.firstMatch
            let low = base.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.7))
            if wide {
                low.press(forDuration: 0.01, thenDragTo: low.withOffset(CGVector(dx: 0, dy: -360)))
            } else {
                // (Closed, only a nudge: the entry's words stay in the picture.)
                let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.6))
                mid.press(forDuration: 0.05, thenDragTo: mid.withOffset(CGVector(dx: 0, dy: -20)), withVelocity: .slow, thenHoldForDuration: 0.3)
            }
        } else {
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -122)), withVelocity: .slow, thenHoldForDuration: 0.2)
            // That shrinks a phone's tab bar to one button at the left (which XCTest can't see): a tap opens it.
            if !wide, !app.tabBars.buttons["Journal"].waitForExistence(timeout: 2) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 52, dy: -52)).tap()
            }
        }
        shot("04-on-this-day")
        // (Scrolled that far, the bar's hidden: back up to it. Beside Today, there's nothing to go back from.)
        if !wide {
            for _ in 0..<3 where !app.buttons["Back"].exists { app.scrollViews.firstMatch.swipeDown() }
            back()
        }

        // Journal's Photos and Stats views, from the pills at the top (not the tab bar's
        // buttons of the same name).
        func journalView(_ current: String, _ mode: String) {
            let pill = ["Journal": "Entries"][mode] ?? mode
            let item = app.buttons["JournalMode-\(pill)"]
            // (Scrolled down, the pills are hidden: back up to them.)
            for _ in 0..<3 where !item.isHittable { app.swipeDown() }
            XCTAssertTrue(item.waitForExistence(timeout: 10))
            item.tap()
        }
        // 2. Journal timeline. (Shrunk by reading down, the tab bar is one button: scrolling up opens it.)
        for _ in 0..<3 where !tab("Journal").exists { app.swipeDown() }
        tab("Journal").tap()
        // In the timeline, whichever view the app was left in (the Journal keeps it).
        for mode in ["Photos", "Songs", "Stats"] where app.journalShowing(mode).waitForExistence(timeout: 1) {
            journalView(mode, "Journal")
        }
        XCTAssertTrue(app.journalShowing("Journal").waitForExistence(timeout: 10))
        func openTimelineEntry(_ text: String) {
            openEntry(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch, text: text)
            XCTAssertTrue(app.buttons["Entry Actions"].waitForExistence(timeout: 10))
        }

        // 3. An entry with formatting and a photo. On a wide screen the Journal shot has it open
        // beside the timeline, and the entry shot is another one.
        if wide {
            openTimelineEntry("Finally made it to Yosemite")
            shot("02-journal")
            openTimelineEntry("Biscuit has discovered")
            shot("03-entry")
        } else {
            shot("02-journal")
            openTimelineEntry("Finally made it to Yosemite")
            shot("03-entry")
            back()
        }
        // Back to the top, where the title bar (and its New Entry) shows again.
        let first = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Finally made it to Yosemite")).firstMatch
        for _ in 0..<8 where !(first.exists && first.isHittable) || !app.buttons["New Entry"].isHittable {
            app.collectionViews.firstMatch.swipeDown()
        }

        // 4. Writing, with the formatting bar, photos and on-device hashtag suggestions.
        app.buttons["New Entry"].tap()
        let editor = app.textViews["Entry"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Photos' AND value == '2 photos'")).firstMatch.waitForExistence(timeout: 90))
        // A fresh simulator shows the one-time "slide to type" tip over the keyboard.
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        editor.typeText("Slow Saturday. Made pour-over with the beans from the farmers market and read on the porch until noon.\nGrateful for:\n- Quiet mornings\nThe first cold brew of fall")
        app.buttons["Hashtags"].tap() // the row: suggestions for what's written, then recent tags
        _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#'")).firstMatch.waitForExistence(timeout: 60)
        _ = app.descendants(matching: .any)["Suggesting hashtags"].waitForNonExistence(timeout: 60)
        // Open the photo drawer from the stack, so the shot shows the photos (the bar and its
        // rows sit on the keyboard, so the keyboard stays up).
        // (By its value: the Journal's Photos pill, under the composer, has the same label.)
        app.buttons.matching(NSPredicate(format: "label == 'Photos' AND value == '2 photos'")).firstMatch.tap()
        sleep(1)
        shot("05-write")
        app.buttons["Cancel"].tap()
        app.buttons["Discard"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        sleep(1)

        // 6. What to write about, on a blank page: the day's calendar over a prompt.
        app.buttons["New Entry"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        // (No tap on the page: on a blank one that brings up Paste / AutoFill over it.)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        if app.buttons["Start Over"].waitForExistence(timeout: 2) { app.buttons["Start Over"].tap() }
        app.buttons["Prompt"].tap()
        XCTAssertTrue(app.staticTexts["AskMeQuestion"].waitForExistence(timeout: 60))
        sleep(1)
        shot("06-ideas")
        app.buttons["Cancel"].tap()
        if app.buttons["Discard"].waitForExistence(timeout: 2) { app.buttons["Discard"].tap() }
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        sleep(1)

        // 7–8. Journal's Photos and Stats views, from the segments in the title bar.
        journalView("Journal", "Photos")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Photo from'")).firstMatch.waitForExistence(timeout: 10))
        sleep(6) // the cells load full-size photos; on a cold cache two seconds showed one of eight
        shot("07-photos")
        journalView("Photos", "Stats")
        XCTAssertTrue(app.statTile("Words").waitForExistence(timeout: 10))
        app.pickStatsYear(Calendar.current.component(.year, from: .now)) // the year's dots, not all the years
        shot("08-stats")

        // 9. Songs: the days that have a song, each with its player.
        journalView("Stats", "Songs")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Blinding Lights")).firstMatch
            .waitForExistence(timeout: 10))
        sleep(2) // the thumbnails
        shot("09-songs")
        journalView("Songs", "Journal")

        // 10. Search: a hashtag's entries, from the hashtag cloud.
        tab("Search").tap()
        XCTAssertTrue(app.staticTexts["Your tags"].waitForExistence(timeout: 10))
        app.buttons["#hiking"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Yosemite")).firstMatch
            .waitForExistence(timeout: 10))
        if app.keyboards.count > 0 { app.swipeDown() }
        if wide {
            // A result open in the pane beside the list.
            openTimelineEntry("Finally made it to Yosemite")
        }
        shot("10-search")
    }
}
