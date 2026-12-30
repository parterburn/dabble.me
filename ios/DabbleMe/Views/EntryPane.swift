import SwiftUI

/// On a wide screen (iPhone Duo open, an iPad), Today, the Journal and Search open entries beside their
/// list rather than over it: the list on the left, the entry on the right, split down the middle
/// so the Duo's fold falls between the two and through neither. On a narrow screen (Duo closed,
/// any other iPhone, iPad Split View) it's the list alone, and entries push over it as before.
///
/// The list keeps its place in the layout either way (it's always the first child), so folding
/// or unfolding doesn't rebuild it: its scroll position and navigation survive.
struct EntryPaneLayout<Content: View>: View {
    /// The entry pane is showing (wide, and a view of the list that opens entries).
    let showsPane: Bool
    @Binding var routing: EntryPaneRouting
    /// The list's bar shares the iPad's floating tab bar's row (Search's, whose search field is
    /// always out): the pane's bar is moved down out of that row, as it is beside the Journal.
    var listBarSharesTabRow = false
    @ViewBuilder var list: Content
    @State private var topInset: CGFloat = 0

    /// The height of the iPad's floating tab bar's row, under the status bar: what the Journal's
    /// bar (and its pane's) is moved down by.
    private var tabRowHeight: CGFloat { 64 }

    /// How far to move the pane's bar down: out of the tab bar's row, on an iPad whose tab bar
    /// hasn't already moved everything down (on iPhone Duo the tabs are a side rail).
    private var paneTopPadding: CGFloat {
        guard listBarSharesTabRow, UIDevice.current.userInterfaceIdiom == .pad,
              topInset < tabRowHeight else { return 0 }
        return tabRowHeight
    }

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
            if showsPane {
                Divider()
                    .ignoresSafeArea()
                EntryPane(routing: $routing)
                    .padding(.top, paneTopPadding)
                    .frame(maxWidth: .infinity)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }
}

extension View {
    /// For a page in the list's stack, while the pane is beside it: up to the divider. On iPhone Duo
    /// open, iOS keeps the room for the tabs at the screen's far edge in the list's stack too,
    /// though that's at the pane's side. (From inside the stack: outside it changes nothing.)
    func reachesPane(_ showsPane: Bool) -> some View {
        ignoresSafeArea(.container, edges: showsPane ? .trailing : [])
    }
}

/// The right-hand pane: the entry picked in the list, or a word on what goes here.
private struct EntryPane: View {
    @Binding var routing: EntryPaneRouting

    var body: some View {
        NavigationStack {
            Group {
                if let entry = routing.paneEntry {
                    // Rebuilt (back from Stats), it opens on the entry it last showed.
                    EntryDetailView(entryID: routing.openID ?? entry.id, startDay: routing.openDay)
                } else {
                    ContentUnavailableView {
                        Label("No entry open", icon: "slab-book")
                    } description: {
                        Text("Pick an entry on the left to read it here.")
                    }
                    .ignoresSafeArea(.keyboard, edges: .bottom) // as EntryDetailView does
                }
            }
            // The entry at the root of the pane has nothing to go back to: deleting it, or
            // "back" from an entry opened over it, closes the pane instead. Swiping its title
            // to another day says which one it now shows.
            .environment(\.entryPane, EntryPaneLink(close: { routing.closePane() },
                                                    showing: { routing.showing($0) },
                                                    showingDay: { routing.showingDay($0) }))
        }
        // A fresh stack each time a row is picked (the same row again too, after swiping to a
        // neighbouring day), so one entry's state isn't carried into the next. The whole stack,
        // not just its first page: an entry opened over it from On This Day would otherwise stay
        // on top, and picking rows on the left would change only the page hidden under it.
        .id(routing.opening)
    }
}

/// How the entry at the root of the entry pane talks back to it: closing it (in place of a Back
/// that has nowhere to go), and saying which entry it shows after a swipe to another day.
struct EntryPaneLink: Sendable {
    let close: @MainActor () -> Void
    let showing: @MainActor (Int) -> Void
    /// A day without an entry that its arrows reached (nil once an entry shows again).
    let showingDay: @MainActor (String?) -> Void
}

/// How an entry pushed onto a list's stack (narrow screens) says where its arrows have taken it,
/// so unfolding moves that entry or day into the pane, not the one first opened.
struct PushedEntryLink: Sendable {
    let showing: @MainActor (_ id: Int, _ day: String?) -> Void
}

extension EnvironmentValues {
    /// Set inside the entry pane (wide screens): see `EntryPaneLayout`.
    @Entry var entryPane: EntryPaneLink? = nil
    /// Set on entries a list pushes (narrow screens): see `EntryPaneRouting.pushedShowing`.
    @Entry var pushedEntry: PushedEntryLink? = nil
}

/// Where a list sends an entry it opens: the pane beside it on a wide screen, or a push onto its
/// navigation stack otherwise. Folding and unfolding move an open entry between the two, so it
/// stays open across the change.
struct EntryPaneRouting {
    /// The entry the pane opened with (wide screens).
    private(set) var paneEntry: EntryRoute?
    /// Counts pane openings: a new page for each.
    private(set) var opening = 0
    /// The entry the pane shows now, when a swipe has moved it on from `paneEntry`.
    private var shownID: Int?
    /// The day without an entry the pane shows, when its arrows have reached one.
    private var shownDay: String?
    /// The entry this pushed onto the stack, while it's the only page there, so unfolding can
    /// move it into the pane.
    private(set) var pushed: EntryRoute?

    /// The entry the pane shows (for its row's tint, and to carry over when folding).
    var openID: Int? { paneEntry == nil ? nil : shownID ?? paneEntry?.id }
    /// The day without an entry the pane shows, if any.
    var openDay: String? { paneEntry == nil ? nil : shownDay }

    /// Opens `route` in the pane, or pushes it onto `path`.
    mutating func open(_ route: EntryRoute, wide: Bool, path: inout NavigationPath) {
        if wide {
            showInPane(route)
        } else {
            path.append(route)
            pushed = path.count == 1 ? route : nil
        }
    }

    /// The pane's entry swiped to another day.
    mutating func showing(_ id: Int) {
        if paneEntry != nil { shownID = id }
    }

    /// The pane's arrows reached a day without an entry (or nil: back on an entry).
    mutating func showingDay(_ day: String?) {
        if paneEntry != nil { shownDay = day }
    }

    /// The entry pushed onto the stack stepped to another entry, or to a day without one.
    mutating func pushedShowing(id: Int, day: String?) {
        if pushed != nil { pushed = EntryRoute(id: id, day: day) }
    }

    mutating func closePane() {
        paneEntry = nil
        shownID = nil
        shownDay = nil
    }

    /// An entry was deleted (from its row's menu, say): it's no longer the one to show.
    mutating func entryDeleted(_ id: Int?) {
        guard let id else { return }
        if openID == id { closePane() }
        if pushed?.id == id { pushed = nil }
    }

    /// The stack's depth changed (Back, or a page pushed by a link this didn't open).
    mutating func pathChanged(count: Int) {
        if count != 1 { pushed = nil }
    }

    /// The screen went wide or narrow: the open entry moves to where it now belongs.
    mutating func widthChanged(wide: Bool, path: inout NavigationPath) {
        if wide {
            // Only the entry this pushed, with nothing over it: an entry opened from another's
            // On This Day keeps its stack.
            guard let pushed, path.count == 1 else { return }
            path = NavigationPath()
            self.pushed = nil
            showInPane(pushed)
        } else if let id = openID {
            let route = EntryRoute(id: id, day: openDay)
            closePane()
            path.append(route)
            pushed = path.count == 1 ? route : nil
        }
    }

    private mutating func showInPane(_ route: EntryRoute) {
        paneEntry = route
        shownID = nil
        shownDay = route.day
        opening += 1
    }
}
