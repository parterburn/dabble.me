import SwiftUI
import Testing
@testable import DabbleMe

/// Where Today, the Journal and Search send an opened entry: beside the list on a wide screen (iPhone Duo
/// open, iPad), pushed over it otherwise, and moved between the two when the phone folds or unfolds.
struct EntryPaneRoutingTests {
    @Test func wideOpensInThePane() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 1), wide: true, path: &path)
        #expect(routing.paneEntry == EntryRoute(id: 1))
        #expect(path.isEmpty)
    }

    @Test func narrowPushes() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 1), wide: false, path: &path)
        #expect(routing.paneEntry == nil)
        #expect(path.count == 1)
    }

    @Test func foldingMovesThePaneEntryOntoTheStack() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 7), wide: true, path: &path)
        routing.widthChanged(wide: false, path: &path)
        #expect(routing.paneEntry == nil)
        #expect(path.count == 1)
        // And back: unfolding puts it beside the list again.
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.paneEntry == EntryRoute(id: 7))
        #expect(path.isEmpty)
    }

    /// A day without an entry that the pane's arrows reached goes with it onto the stack and back.
    @Test func foldingKeepsAnEmptyDay() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 7), wide: true, path: &path)
        routing.showingDay("2024-06-21")
        #expect(routing.openDay == "2024-06-21")
        routing.widthChanged(wide: false, path: &path)
        #expect(routing.pushed == EntryRoute(id: 7, day: "2024-06-21"))
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.openDay == "2024-06-21")
        // Back on an entry: no day to carry.
        routing.showingDay(nil)
        #expect(routing.openDay == nil)
    }

    /// Stepping while folded: unfolding opens where the arrows got to, not the day folded on.
    @Test func unfoldingFollowsStepsOnTheStack() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 3), wide: false, path: &path)
        routing.pushedShowing(id: 3, day: "2024-06-22")
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.paneEntry == EntryRoute(id: 3, day: "2024-06-22"))
        #expect(routing.openDay == "2024-06-22")
    }

    @Test func unfoldingMovesAPushedEntryIntoThePane() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 3), wide: false, path: &path)
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.paneEntry == EntryRoute(id: 3))
        #expect(path.isEmpty)
    }

    @Test func unfoldingLeavesADeeperStackAlone() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 3), wide: false, path: &path)
        routing.open(EntryRoute(id: 4), wide: false, path: &path)
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.paneEntry == nil)
        #expect(path.count == 2)
    }

    @Test func goingBackForgetsThePushedEntry() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 3), wide: false, path: &path)
        path.removeLast()
        routing.pathChanged(count: path.count)
        // A page pushed some other way isn't taken for the entry.
        path.append(EntryRoute(id: 9))
        routing.pathChanged(count: path.count)
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.paneEntry == nil)
        #expect(path.count == 1)
    }

    @Test func deletingTheOpenEntryClosesThePane() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 5), wide: true, path: &path)
        routing.entryDeleted(6)
        #expect(routing.paneEntry == EntryRoute(id: 5))
        routing.entryDeleted(5)
        #expect(routing.paneEntry == nil)
    }

    @Test func foldingCarriesTheEntrySwipedTo() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 1), wide: true, path: &path)
        routing.showing(2) // the title swiped to the next day
        #expect(routing.openID == 2)
        routing.widthChanged(wide: false, path: &path)
        #expect(routing.openID == nil)
        #expect(routing.pushed == EntryRoute(id: 2))
        routing.entryDeleted(2)
        #expect(routing.pushed == nil)
    }

    @Test func pickingTheSameRowAgainOpensItFresh() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.open(EntryRoute(id: 1), wide: true, path: &path)
        let first = routing.opening
        routing.showing(2)
        routing.open(EntryRoute(id: 1), wide: true, path: &path)
        #expect(routing.opening != first)
        #expect(routing.openID == 1)
    }

    @Test func foldingWithNothingOpenChangesNothing() {
        var routing = EntryPaneRouting()
        var path = NavigationPath()
        routing.widthChanged(wide: false, path: &path)
        routing.widthChanged(wide: true, path: &path)
        #expect(routing.paneEntry == nil)
        #expect(path.isEmpty)
    }
}

/// Today splits only once it lists an entry to open.
struct TodayHasEntryToOpenTests {
    private let past = EntrySummary(id: 1, date: "2025-12-23", excerpt: "Snow", imageUrl: nil, imageProcessing: false,
                                    hashtags: [], updatedAt: "2025-12-23T00:00:00Z")

    private func today(onThisDay: [EntrySummary] = [], available: Bool = true, throwback: EntrySummary? = nil) -> TodaySummary {
        TodaySummary(date: "2026-12-23", entry: nil, onThisDay: onThisDay, onThisDayAvailable: available,
                     prompt: nil, throwback: throwback)
    }

    @Test func nothingWrittenKeepsTheWholeWidth() {
        #expect(!today().hasEntryToOpen)
    }

    @Test func aLookBackCanBeOpened() {
        #expect(today(onThisDay: [past]).hasEntryToOpen)
        #expect(today(throwback: past).hasEntryToOpen)
    }

    /// A free account's Today doesn't show the throwback.
    @Test func aHiddenThrowbackDoesNotCount() {
        #expect(!today(available: false, throwback: past).hasEntryToOpen)
    }
}
