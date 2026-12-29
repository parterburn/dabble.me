import SwiftUI

/// Journal > Calendar: Jump to a Day's calendar as a page. A written day (a dot under it) opens its
/// entry, with Back to here; a day without one opens the composer on it.
struct JournalCalendarView: View {
    /// Changes each time its pill is tapped: the calendar turns to this month.
    let showsToday: Int
    @Environment(AppModel.self) private var model
    /// A new calendar after each day picked or written, and on coming Back from an entry (perhaps
    /// deleted there): the dots are right, and the same day can be tapped again. It opens on the
    /// month it was on.
    @State private var turns = 0

    var body: some View {
        ScrollView {
            DayPickerCalendar(showsToday: showsToday) { finish() }
                .id(turns)
                .frame(height: 440)
                .padding(8)
                .well()
                .frame(maxWidth: 480)
                .padding(12)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize) // nothing to read down to, so the pills stay
        .paperPage()
        .onAppear { turns += 1 }
        .onChange(of: model.composingDay == nil) { _, closed in if closed { turns += 1 } }
    }

    private func finish() {
        if let day = model.writeAfterDayPicker {
            model.dayPickerOpensOn = day
            model.finishDayPicker()
        } else if let day = model.pickedDay {
            model.pickedDay = nil
            model.dayPickerOpensOn = day
            model.openDay(day, over: .calendar)
        }
        turns += 1
    }
}
