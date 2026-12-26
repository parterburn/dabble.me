import SwiftUI

/// The year's Rewind: a look back at a year of the journal as a run of full-screen cards, tapped
/// through like a story (the right of the screen goes on, the left edge goes back, and on from
/// the last card closes it). Counts, the
/// people and places named, songs, hashtags and photos are worked out on the device; with Apple
/// Intelligence on, a few lines are written there too (what each quarter and the biggest month
/// held, a phrase for each person, the line of the year, the year in a few words) and kept for
/// next time; without it every other card still shows, and the last says how to turn it on where
/// the device has it. The last card always offers Stats. PRO: opened from Stats' year row (any
/// year, any time), a dabble.me/rewind link and, around the new year, Today's card.
struct RewindView: View {
    let year: Int
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rewind: Rewind?
    @State private var story = RewindStory()
    @State private var error: String?
    /// 0…1 while the year is read and (with Apple Intelligence) its lines written.
    @State private var progress = 0.0
    @State private var isWriting = false
    @State private var index = 0
    /// The year's entries as the Journal lists them, by id: what a held photo previews.
    @State private var summaries: [Int: EntrySummary] = [:]

    var body: some View {
        ZStack {
            if let rewind {
                cards(for: rewind)
            } else {
                loading
            }
        }
        .statusBarHidden()
        .task { await load() }
    }

    // MARK: - Loading

    private var loading: some View {
        ZStack {
            Tone.paper.background.ignoresSafeArea()
            VStack(spacing: 18) {
                // The tape deck's rewind before the title, as on Today's card.
                HStack(alignment: .center, spacing: 12) {
                    appIcon("slab-backward")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 36, height: 36)
                        .accessibilityHidden(true)
                    Text("\(String(year)) Rewind")
                        .font(.custom("InstrumentSerif-Regular", size: 54))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .foregroundStyle(Tone.paper.text)
                if let error {
                    Text(error)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Tone.paper.text.opacity(0.7))
                    Button("Close") { dismiss() }
                        .filledButtonStyle()
                        .buttonBorderShape(.capsule)
                } else {
                    ProgressView(value: progress)
                        .tint(Color("AccentColor"))
                        .frame(width: 180)
                    Text(isWriting ? "Picking out the good parts…" : "Rewinding the tape…")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Tone.paper.text.opacity(0.7))
                        .accessibilityIdentifier("RewindLoading")
                }
            }
            .padding(32)
        }
        .overlay(alignment: .topTrailing) { closeButton(on: .paper).padding(.trailing, 16).padding(.top, 8) }
        .environment(\.colorScheme, .light)
    }

    private func load() async {
        guard rewind == nil else { return }
        do {
            var summaries = try await model.entries(year: year)
            #if DEBUG
            // Screenshots and UI tests without stored photos: -DabbleDebugRewindPhotos YES gives two
            // entries in three a stand-in photo from the development server.
            if UserDefaults.standard.bool(forKey: "DabbleDebugRewindPhotos") {
                // Pictures the development server has on hand.
                let standIns = ["baby", "runner", "first-date", "anxious", "untamed", "monkey-wrench", "caste", "born-a-crime", "second-mountain"]
                summaries = summaries.map { summary in
                    guard summary.imageUrl == nil, summary.id % 3 != 0 else { return summary }
                    var copy = summary
                    copy = EntrySummary(id: copy.id, date: copy.date, excerpt: copy.excerpt,
                                        imageUrl: AppConfig.webURL("assets/\(standIns[copy.id % standIns.count]).jpg").absoluteString, imageProcessing: false,
                                        hashtags: copy.hashtags, updatedAt: copy.updatedAt, previewText: copy.previewText,
                                        yearsAgo: copy.yearsAgo, datedHashtags: copy.datedHashtags, songs: copy.songs,
                                        previewTruncated: copy.previewTruncated, wordCount: copy.wordCount)
                    return copy
                }
            }
            #endif
            self.summaries = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            progress = 0.25
            let tagDates = (try? await model.tagDates())?.hashtags ?? []
            let ownName = model.me?.firstName
            let year = year
            let built = await Task.detached(priority: .userInitiated) {
                Rewind.build(year: year, summaries: summaries, ownName: ownName, tagDates: tagDates)
            }.value
            progress = 0.4
            guard built.entries.count >= RewindSeason.minimumEntries else {
                error = "There aren't enough entries in \(String(year)) for a Rewind yet."
                return
            }
            if JournalIntelligence.isEnabled(for: model.me) {
                if let saved = RewindStory.saved(for: built) {
                    story = saved
                } else {
                    isWriting = true
                    story = await JournalIntelligence.rewindStory(for: built) { progress = 0.4 + 0.6 * $0 }
                    guard !Task.isCancelled else { return }
                    story.save(for: built)
                }
            }
            progress = 1
            withAnimation(.easeOut(duration: 0.3)) { rewind = built }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: - Cards

    private enum Card: Hashable {
        case cover, showedUp, month, gap, people, places, soundtrack, hashtags, chapters, line, photos, closing
    }

    /// The cards this year has something for, in order.
    private func deck(_ rewind: Rewind) -> [Card] {
        var deck: [Card] = [.cover, .showedUp]
        if rewind.biggestMonth != nil { deck.append(.month) }
        if rewind.longestGap != nil { deck.append(.gap) }
        if !rewind.people.isEmpty { deck.append(.people) }
        if rewind.places.count >= 2 { deck.append(.places) }
        if !rewind.songs.isEmpty { deck.append(.soundtrack) }
        if !rewind.hashtags.isEmpty { deck.append(.hashtags) }
        if (story.chapters?.count ?? 0) >= 2 { deck.append(.chapters) }
        if story.line != nil { deck.append(.line) }
        if !rewind.photos.isEmpty { deck.append(.photos) }
        // Last: the year summed up, and the way on to Stats.
        deck.append(.closing)
        return deck
    }

    private func tone(for card: Card) -> Tone {
        switch card {
        case .cover: .marigold
        case .showedUp: .ink
        case .month: .olive
        case .gap: .sage
        case .people: .clay
        case .places: .sky
        case .soundtrack: .ink
        case .hashtags: .paper
        case .chapters: .sage
        case .line: .olive
        case .photos: .paper
        case .closing: .marigold
        }
    }

    private func cards(for rewind: Rewind) -> some View {
        let deck = deck(rewind)
        let card = deck[min(index, deck.count - 1)]
        let tone = tone(for: card)
        return GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                tone.background.ignoresSafeArea()
                content(card, rewind)
                    .foregroundStyle(tone.text)
                    .padding(.horizontal, 24)
                    .padding(.top, 56)
                    .padding(.bottom, 30)
                    .frame(maxWidth: 560, maxHeight: .infinity, alignment: .topLeading)
                    .frame(maxWidth: .infinity)
                    .id(card)
                    .transition(.opacity)
            }
            .contentShape(.rect)
            // The story's taps: the left edge goes back, anywhere else goes on, and on from the
            // last card closes it.
            .onTapGesture(coordinateSpace: .local) { point in
                move(point.x < geometry.size.width * 0.3 ? -1 : 1, in: deck)
            }
            // How far along, across the bottom.
            .overlay(alignment: .bottom) {
                HStack(spacing: 3) {
                    ForEach(deck.indices, id: \.self) { step in
                        Capsule()
                            .fill(tone.text.opacity(step <= index ? 1 : 0.25))
                            .frame(height: 3)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            }
            .overlay(alignment: .topTrailing) { closeButton(on: tone).padding(.trailing, 14).padding(.top, 6) }
        }
        .animation(.easeOut(duration: 0.22), value: index)
        .environment(\.colorScheme, .light) // the cards bring their own colors
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Next") { move(1, in: deck) }
        .accessibilityAction(named: "Previous") { move(-1, in: deck) }
    }

    private func move(_ by: Int, in deck: [Card]) {
        if by > 0, index >= deck.count - 1 {
            dismiss()
        } else {
            index = min(max(index + by, 0), deck.count - 1)
        }
    }

    private func closeButton(on tone: Tone) -> some View {
        Button { dismiss() } label: {
            appIcon("slab-close")
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .foregroundStyle(tone.text)
                .frame(width: 40, height: 40)
                .background(tone.text.opacity(0.12), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    @ViewBuilder
    private func content(_ card: Card, _ rewind: Rewind) -> some View {
        switch card {
        case .cover: cover(rewind)
        case .showedUp: showedUp(rewind)
        case .month: month(rewind)
        case .gap: gap(rewind)
        case .people: people(rewind)
        case .places: places(rewind)
        case .soundtrack: soundtrack(rewind)
        case .hashtags: hashtags(rewind)
        case .chapters: chapters(rewind)
        case .line: line(rewind)
        case .photos: photos(rewind)
        case .closing: closing(rewind)
        }
    }

    // MARK: - Each card

    private func cover(_ rewind: Rewind) -> some View {
        let photos = rewind.photos
        let name = model.me?.firstName.map { "\($0)’s journal" } ?? "Your journal"
        return VStack(alignment: .leading, spacing: 10) {
            Kicker("\(name), \(rewind.span)")
            Big("\(String(year)) Rewind", size: 84)
            Text(photos.isEmpty
                ? "\(entries(rewind.entries.count)). Here’s what you wrote down."
                : "\(entries(rewind.entries.count)) and \(photos.count == 1 ? "a photo" : "\(photos.count) photos"). Here’s what you wrote down.")
                .font(.system(.title3, design: .serif))
            Spacer(minLength: 12)
            // A few from across the year.
            PhotoSpread(entries: Rewind.photos(from: photos, limit: 4))
            Spacer(minLength: 12)
            Text("Tap to go on. Tap the left edge to go back.")
                .font(.footnote)
                .opacity(0.7)
        }
    }

    private func showedUp(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Kicker("You showed up")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Big(rewind.entries.count.formatted(), size: 130)
                Text(rewind.entries.count == 1 ? "time" : "times").font(.system(.title, design: .serif, weight: .semibold))
            }
            Text("Every bright square is a day you wrote something.")
                .font(.system(.body, design: .serif))
                .opacity(0.85)
            YearDots(year: year, days: rewind.days, through: model.today?.day ?? JournalDay(localDate: .now))
                .padding(.vertical, 8)
            VStack(alignment: .leading, spacing: 8) {
                fact("~\(rounded(rewind.wordCount))", "words, about \(rewind.averageWords.formatted()) an entry")
                if !rewind.photos.isEmpty {
                    fact(rewind.photos.count.formatted(), rewind.photos.count == 1 ? "entry came with a photo" : "entries came with photos")
                }
                if let day = rewind.busiestWeekday {
                    fact(String(day.name.prefix(3)), "your day, with \(entries(day.count))")
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func fact(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(value)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(.subheadline)
                .opacity(0.85)
        }
        .accessibilityElement(children: .combine)
    }

    private func month(_ rewind: Rewind) -> some View {
        let month = rewind.biggestMonth ?? (1, 0)
        let photos = Rewind.photos(from: rewind.entries(inMonth: month.month), limit: 4)
        return VStack(alignment: .leading, spacing: 10) {
            Kicker("Your biggest month")
            Big(Rewind.monthName(month.month), size: 110)
            Text([entries(month.count) + ".", story.monthCaption].compactMap { $0 }.joined(separator: " "))
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            PhotoSpread(entries: photos)
            Spacer(minLength: 0)
        }
    }

    private func gap(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Kicker("Your longest silence")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Big((rewind.longestGap?.days ?? 0).formatted(), size: 130)
                Text("days").font(.system(.title, design: .serif, weight: .semibold))
            }
            if let gap = rewind.longestGap {
                Text("\(gap.from.formatted(.dateTime.month(.wide).day())) to \(gap.to.formatted(.dateTime.month(.wide).day())). Then you picked it back up.")
                    .font(.system(.title3, design: .serif))
                // The last photo before it and the first after.
                Spacer(minLength: 12)
                PhotoSpread(entries: [rewind.photos.last { $0.day <= gap.from }, rewind.photos.first { $0.day >= gap.to }].compactMap { $0 })
            }
            Spacer(minLength: 0)
        }
    }

    private func people(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker("Who showed up most")
            ForEach(Array(rewind.people.prefix(3).enumerated()), id: \.element.id) { rank, person in
                HStack(alignment: .center, spacing: 14) {
                    Text("\(rank + 1)")
                        .font(.custom("InstrumentSerif-Regular", size: 44))
                        .opacity(0.6)
                        .frame(width: 28, alignment: .leading)
                    // A photo from an entry that names them (their latest), when there is one.
                    if let photo = rewind.entries(mentioning: person).last(where: { $0.imageUrl != nil }) {
                        Print(entry: photo, showsDate: false)
                            .frame(width: 66)
                            .rotationEffect(.degrees(rank.isMultiple(of: 2) ? -3 : 3))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.name)
                            .font(.custom("InstrumentSerif-Regular", size: 56))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text([entries(person.count), story.peopleCaptions[person.id]].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(.subheadline, design: .serif))
                            .opacity(0.9)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Text("Counted by the entries that use their names.")
                .font(.footnote)
                .opacity(0.75)
                .padding(.top, 4)
            Spacer(minLength: 8)
            // More of the days they were in.
            PhotoSpread(entries: Rewind.photos(from: rewind.people.prefix(3).flatMap { rewind.entries(mentioning: $0) }
                .reduce(into: [Rewind.Entry]()) { seen, entry in if !seen.contains(entry) { seen.append(entry) } }
                .sorted { $0.day < $1.day }, limit: 4))
            Spacer(minLength: 0)
        }
    }

    private func places(_ rewind: Rewind) -> some View {
        let places = Array(rewind.places.prefix(6))
        return VStack(alignment: .leading, spacing: 10) {
            Kicker("You got around")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Big(rewind.places.count.formatted(), size: 130)
                Text("places").font(.system(.title, design: .serif, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(places) { place in
                    dated(place.firstDay.formatted(.dateTime.month(.abbreviated)), place.name)
                }
            }
            Text("The places your entries name.")
                .font(.footnote)
                .opacity(0.75)
                .padding(.top, 4)
            Spacer(minLength: 8)
            PhotoSpread(entries: Rewind.photos(from: places.flatMap { rewind.entries(mentioning: $0) }
                .reduce(into: [Rewind.Entry]()) { seen, entry in if !seen.contains(entry) { seen.append(entry) } }
                .sorted { $0.day < $1.day }, limit: 4))
            Spacer(minLength: 0)
        }
    }

    private func dated(_ date: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(date.uppercased())
                .font(.caption.weight(.semibold))
                .opacity(0.7)
                .frame(width: 44, alignment: .leading)
            Text(text)
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func soundtrack(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker("Your \(String(year)) soundtrack")
            ForEach(Array(rewind.songs.prefix(4).enumerated()), id: \.offset) { index, item in
                HStack(alignment: .center, spacing: 14) {
                // The photo from the day it was saved, when that day has one.
                if let photo = rewind.entry(on: item.day), photo.imageUrl != nil {
                    Print(entry: photo, showsDate: false)
                        .frame(width: 72)
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -3 : 3))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("“\(item.song.title ?? "A song")”")
                        .font(.custom("InstrumentSerif-Regular", size: 38))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Text([item.song.artists.joined(separator: ", "), item.day.formatted(.dateTime.month(.wide).day())]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                        .opacity(0.85)
                    Link(destination: item.song.spotifyUrl) {
                        Label("Play on Spotify", icon: "slab-music")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.14), in: .capsule)
                    }
                    .padding(.top, 2)
                }
                }
            }
            if rewind.songs.count > 4 {
                Text("And \(rewind.songs.count - 4) more in Journal › Songs.")
                    .font(.footnote)
                    .opacity(0.75)
            }
            // Where the songs' own days have no photo: the ones from around then.
            let shown = rewind.songs.prefix(4)
            if !shown.contains(where: { rewind.entry(on: $0.day)?.imageUrl != nil }) {
                Spacer(minLength: 8)
                PhotoSpread(entries: shown.compactMap { song in rewind.photos.last { $0.day <= song.day } ?? rewind.photos.first }
                    .reduce(into: [Rewind.Entry]()) { seen, entry in if !seen.contains(entry) { seen.append(entry) } })
            }
            Spacer(minLength: 0)
        }
    }

    private func hashtags(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Kicker("What you tagged")
            if let top = rewind.hashtags.first {
                Big("#\(top.tag)", size: 84)
                Text("Your most used hashtag, on \(entries(top.count)).")
                    .font(.system(.title3, design: .serif))
            }
            FlowLayout(spacing: 8) {
                ForEach(rewind.hashtags.dropFirst().prefix(8)) { tag in
                    Text("#\(tag.tag) \(tag.count)")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color("AccentColor").opacity(0.14), in: .capsule)
                }
            }
            if !rewind.milestones.isEmpty {
                Kicker("Along the way").padding(.top, 8)
                ForEach(rewind.milestones.prefix(4)) { milestone in
                    Text("#\(milestone.tag): \(milestone.years == 1 ? "1 year" : "\(milestone.years) years") in \(String(year))")
                        .font(.system(.title3, design: .serif))
                }
            }
            Spacer(minLength: 8)
            // Days with the most used tag (or, with none photographed, any tagged day).
            let tagged = rewind.entries.filter { entry in rewind.hashtags.first.map { top in entry.hashtags.contains { $0.lowercased() == top.tag.lowercased() } } ?? false }
            PhotoSpread(entries: Rewind.photos(from: tagged.contains { $0.imageUrl != nil } ? tagged : rewind.entries.filter { !$0.hashtags.isEmpty }, limit: 4))
            Spacer(minLength: 0)
        }
    }

    private func line(_ rewind: Rewind) -> some View {
        let day = story.lineDay.flatMap(JournalDay.init)
        // That day's photo, or the one nearest before it.
        let photo = day.flatMap { day in rewind.photos.last { $0.day <= day } }
        return VStack(alignment: .leading, spacing: 14) {
            Kicker("Line of the year")
            Text("“\(story.line ?? "")”")
                .font(.custom("InstrumentSerif-Regular", size: 40))
                .lineSpacing(2)
                .minimumScaleFactor(0.5)
                .fixedSize(horizontal: false, vertical: false)
            if let day {
                Text("You, \(day.formatted(.dateTime.month(.wide).day()))")
                    .font(.system(.subheadline, design: .serif))
                    .opacity(0.85)
            }
            Spacer(minLength: 8)
            PhotoSpread(entries: [photo].compactMap { $0 })
            Spacer(minLength: 0)
        }
    }

    /// The year a quarter at a time, in a line each (Apple Intelligence's).
    private func chapters(_ rewind: Rewind) -> some View {
        let chapters = rewind.chapters.filter { story.chapters?[String($0.quarter)] != nil }
        return VStack(alignment: .leading, spacing: 14) {
            Kicker("How \(String(year)) went")
            ForEach(chapters) { chapter in
                VStack(alignment: .leading, spacing: 3) {
                    Text(chapter.shortName)
                        .font(.caption.weight(.semibold))
                        .opacity(0.7)
                    Text(story.chapters?[String(chapter.quarter)] ?? "")
                        .font(.system(.title3, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 8)
            // One from each stretch.
            PhotoSpread(entries: chapters.compactMap { Rewind.photos(from: $0.entries, limit: 1).first })
            Spacer(minLength: 0)
        }
    }

    private func photos(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Kicker("Every photo from \(String(year))")
            Text("Hold a photo to peek at that day. Tap to go on.")
                .font(.footnote)
                .opacity(0.7)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 4)], spacing: 4) {
                    ForEach(rewind.photos.reversed()) { entry in
                        // Not a button: a tap here goes on like one anywhere else (landing in an
                        // entry mid-story was a jolt). Held, the day previews, and a tap on the
                        // preview opens it.
                        Color.black.opacity(0.08)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                AsyncImage(url: entry.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                            }
                            .clipShape(.rect(cornerRadius: 6))
                            .contentShape(.rect)
                            .held(previewing: summaries[entry.id]) { open(entry) }
                            .accessibilityElement()
                            .accessibilityLabel("Photo from \(entry.day.long)")
                            .accessibilityAction(named: "Open Entry") { open(entry) }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    /// The Journal opens the entry, once this has closed, over its Photos: going back from it
    /// lands among the pictures, not in the list.
    private func open(_ entry: Rewind.Entry) {
        dismiss()
        model.selectedTab = .journal
        model.openEntryOver = .photos
        model.openEntryRequest = entry.id
    }

    /// The last card: the year in a few words (Apple Intelligence's) or its counts, and Stats.
    private func closing(_ rewind: Rewind) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let words = story.sixWords {
                Kicker("\(String(year)), in a few words")
                Text(words)
                    .font(.custom("InstrumentSerif-Regular", size: 64))
                    .lineSpacing(0)
                    .minimumScaleFactor(0.5)
            } else {
                Kicker("That’s \(String(year))")
                Big(entries(rewind.entries.count), size: 84)
                Text("\(rewind.days.count == 1 ? "One day" : "\(rewind.days.count.formatted()) days") you’ll be able to look back on. Keep writing them down.")
                    .font(.system(.title3, design: .serif))
            }
            // Where the device has Apple Intelligence and it's off: what turning it on adds.
            if story.isEmpty, let off = JournalIntelligence.turnedOff(for: model.me) {
                Label {
                    Text("There’s more to this Rewind with Apple Intelligence: how each part of the year went, your line of the year, and \(String(year)) in a few words. It’s all written on this device. Turn it on in \(off == .inSystemSettings ? "the Settings app, under Apple Intelligence & Siri" : "Dabble Me’s Settings, under Apple Intelligence"), then open your Rewind again.")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    appIcon("slab-sparkles")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.35), in: .rect(cornerRadius: 12))
                .accessibilityIdentifier("RewindAppleIntelligenceHint")
            }
            Spacer(minLength: 8)
            // A last few, from between the ones the cover showed.
            PhotoSpread(entries: Rewind.photos(from: Array(rewind.photos.dropFirst().dropLast()), limit: 3))
            Spacer(minLength: 8)
            // Every Rewind ends here: the numbers behind it, for this year and the others.
            Button {
                dismiss()
                model.selectedTab = .journal
                model.statsRequest += 1
            } label: {
                HStack(spacing: 8) {
                    Text("See All Stats")
                    appIcon("slab-angle-right")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 12, height: 12)
                }
                .font(.headline)
                .foregroundStyle(Tone.ink.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Tone.ink.background, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            Text("Or tap anywhere else to close.")
                .font(.footnote)
                .opacity(0.7)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
        }
    }

    private func entries(_ count: Int) -> String {
        count == 1 ? "1 entry" : "\(count.formatted()) entries"
    }

    /// "4,000" for 4,137: a round number reads better after "~".
    private func rounded(_ words: Int) -> String {
        let step = words >= 10_000 ? 1_000 : words >= 1_000 ? 100 : 10
        return (Int((Double(words) / Double(step)).rounded()) * step).formatted()
    }
}

private extension View {
    /// Held, the entry previews (a tap on the preview opens it); nothing where it isn't to hand.
    @ViewBuilder
    func held(previewing summary: EntrySummary?, open: @escaping () -> Void) -> some View {
        if let summary { entryPreview(summary, open: open) } else { self }
    }
}

/// A card's colors: Dabble's paper, ink and olive, and a few accents beside them. The same in
/// Light and Dark Mode: the cards are their own little world.
private struct Tone {
    let background: Color
    let text: Color

    private static let inkColor = Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x14 / 255)
    private static let paperColor = Color(red: 0xF9 / 255, green: 0xF7 / 255, blue: 0xF3 / 255)

    static let paper = Tone(background: paperColor, text: inkColor)
    static let ink = Tone(background: inkColor, text: paperColor)
    static let olive = Tone(background: Color(red: 0x5C / 255, green: 0x66 / 255, blue: 0x54 / 255), text: paperColor)
    static let sage = Tone(background: Color(red: 0xD9 / 255, green: 0xDE / 255, blue: 0xCF / 255), text: inkColor)
    static let marigold = Tone(background: Color(red: 0xEC / 255, green: 0xB5 / 255, blue: 0x4A / 255), text: inkColor)
    static let clay = Tone(background: Color(red: 0xB8 / 255, green: 0x57 / 255, blue: 0x3A / 255), text: paperColor)
    static let sky = Tone(background: Color(red: 0xB4 / 255, green: 0xCB / 255, blue: 0xD8 / 255), text: inkColor)
}

/// The small line over a card's headline.
private struct Kicker: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A card's headline number or word, in the wordmark's Instrument Serif, as large as fits its line.
private struct Big: View {
    let text: String
    let size: CGFloat
    init(_ text: String, size: CGFloat) {
        self.text = text
        self.size = size
    }

    var body: some View {
        Text(text)
            .font(.custom("InstrumentSerif-Regular", size: size))
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .padding(.vertical, -size * 0.08) // the face's line is taller than its letters
    }
}

/// A few of the year's photos, set down like prints: overlapping, a little askew.
private struct PhotoSpread: View {
    let entries: [Rewind.Entry]

    var body: some View {
        if !entries.isEmpty {
            HStack(spacing: entries.count > 3 ? -22 : -12) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    Print(entry: entry)
                        .rotationEffect(.degrees([-4.0, 2.5, -1.5, 3.5][index % 4]))
                        .offset(y: index.isMultiple(of: 2) ? 0 : 10)
                        .zIndex(Double(index))
                }
            }
            // One photo alone is a print, not a poster.
            .frame(maxWidth: entries.count == 1 ? 210 : .infinity, maxHeight: 250)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }
    }
}

/// One photo as a print: a white edge, its date written underneath.
private struct Print: View {
    let entry: Rewind.Entry
    var showsDate = true

    var body: some View {
        VStack(spacing: 0) {
            Color.black.opacity(0.1)
                .aspectRatio(showsDate ? 0.86 : 1, contentMode: .fit)
                .overlay {
                    AsyncImage(url: entry.thumbnail) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                }
                .clipped()
            if showsDate {
                Text(entry.day.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.system(size: 10, weight: .medium, design: .serif))
                    .foregroundStyle(Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x14 / 255).opacity(0.75))
                    .lineLimit(1)
                    .padding(.top, 4)
            }
        }
        .padding(showsDate ? 5 : 3)
        .padding(.bottom, showsDate ? 1 : 0)
        .background(.white)
        .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
    }
}

/// The year as Stats draws it: a column a week (Sunday on top), the months named along the top,
/// here all on one screen. A square is filled for a day with an entry, faint for one without, and
/// fainter still for days yet to come.
private struct YearDots: View {
    let year: Int
    let days: Set<String>
    let through: JournalDay

    /// The year's weeks, each Sunday to Saturday (nil outside the year).
    private var weeks: [[String?]] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year, month: 12, day: 31)),
              var day = calendar.date(byAdding: .day, value: -(calendar.component(.weekday, from: start) - 1), to: start) else { return [] }
        var weeks: [[String?]] = []
        while day <= end {
            var week: [String?] = []
            for _ in 0..<7 {
                week.append(day >= start && day <= end ? JournalDay(localDate: day, calendar: calendar).iso : nil)
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            }
            weeks.append(week)
        }
        return weeks
    }

    var body: some View {
        let weeks = weeks
        GeometryReader { geometry in
            let gap: CGFloat = 1.5
            let count = CGFloat(max(weeks.count, 1))
            let cell = max(2, (geometry.size.width - gap * (count - 1)) / count)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: gap) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { index, week in
                        Text(monthLabel(weeks, at: index) ?? "")
                            .font(.system(size: 9, weight: .semibold))
                            .opacity(0.65)
                            .fixedSize()
                            .frame(width: cell, height: 11, alignment: .leading)
                    }
                }
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: gap) {
                            ForEach(0..<7, id: \.self) { row in
                                RoundedRectangle(cornerRadius: cell * 0.25)
                                    .opacity(opacity(week[row]))
                                    .frame(width: cell, height: cell)
                            }
                        }
                    }
                }
            }
        }
        .aspectRatio(53.0 / 10.2, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Calendar of \(String(year)): \(days.count) days with an entry")
    }

    /// "JAN" over the first whole week of each month.
    private func monthLabel(_ weeks: [[String?]], at index: Int) -> String? {
        func month(_ week: [String?]) -> String? { week.compactMap { $0 }.last.map { String($0.dropFirst(5).prefix(2)) } }
        guard let this = month(weeks[index]), index == 0 || month(weeks[index - 1]) != this, let number = Int(this) else { return nil }
        return Calendar.current.shortMonthSymbols[number - 1].uppercased()
    }

    private func opacity(_ iso: String?) -> Double {
        guard let iso else { return 0 }
        if days.contains(iso) { return 1 }
        return iso > through.iso ? 0.07 : 0.2
    }
}

/// Today's card for the year's Rewind around the new year (`RewindSeason.isHeadline`), once the
/// year has `RewindSeason.minimumEntries`: olive, the tape deck's rewind before its title, and
/// (from `RewindSeason.stripMinimumEntries`) the year's writing days as a strip of dots. Tapped,
/// it opens the Rewind (a free account gets `RewindTeaser`: a few counts and the way to PRO);
/// swiped off either side, it's gone until next season. Opened, it stays for five days more.
struct RewindBanner: View {
    let year: Int
    /// The year's days with an entry (YYYY-MM-DD).
    let days: Set<String>
    let today: JournalDay
    /// PRO opens the Rewind; free, the teaser.
    let isPro: Bool
    /// The Rewind (or the teaser) was opened and has closed: the card stays.
    let opened: () -> Void
    /// Swiped away.
    let dismiss: () -> Void
    @State private var showing = false
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var swiped = false
    /// A sideways drag is under way (or just ended): the touch that ends it isn't a tap.
    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            guard !dragging else { return }
            showing = true
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    // The tape deck's rewind leading the title, a little under the wordmark's size.
                    HStack(alignment: .center, spacing: 7) {
                        appIcon("slab-backward")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 17, height: 17)
                        Text("\(String(year)) Rewind")
                            .font(.custom("InstrumentSerif-Regular", size: 24))
                    }
                    // What a tap does (the Rewind itself has the counts). In January the year is
                    // last year.
                    Text(String(year) == today.year ? "Tap to see how you journaled this year." : "Tap to see how you journaled in \(String(year)).")
                        .font(.subheadline)
                        .opacity(0.9)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // A few dots would look thin: the strip waits for a fuller year.
                if days.count >= RewindSeason.stripMinimumEntries {
                    YearStrip(year: year, days: days, through: today)
                }
            }
            // The color the filled buttons use on the accent: white on the light theme's olive,
            // dark on the dark theme's pale sage.
            .foregroundStyle(Color("OnAccent"))
            .padding(.horizontal, 18)
            // The serif title carries extra room above its letters, so the top pad is the
            // smaller one: to the eye the card then sits a touch heavier at the bottom.
            .padding(.top, 10)
            .padding(.bottom, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color("AccentColor"), in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .offset(x: offset)
        .opacity(width > 0 ? 1 - min(abs(offset) / width, 1) * 0.6 : 1)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        // Sideways only (a drag that's mostly up or down is the list scrolling): past a third
        // of the way, or flicked, it slides off that side; otherwise it springs back.
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) || offset != 0 else { return }
                    dragging = true
                    offset = value.translation.width
                }
                .onEnded { value in
                    // The button hears the same lift (before or after this): it stays shut a
                    // moment longer, so letting go of a drag doesn't open the Rewind. (Every
                    // ending, a drag back to where it started included.)
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        dragging = false
                    }
                    guard offset != 0 else { return }
                    let flung = abs(value.predictedEndTranslation.width) > max(width, 1) * 0.7
                    if abs(offset) > max(width, 1) / 3 || flung {
                        swipeAway(to: (flung ? value.predictedEndTranslation.width : offset) < 0 ? -1 : 1)
                    } else {
                        withAnimation(.snappy(duration: 0.25)) { offset = 0 }
                    }
                }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: swiped)
        .fullScreenCover(isPresented: $showing, onDismiss: opened) {
            if isPro { RewindView(year: year) } else { RewindTeaser(year: year) }
        }
        .accessibilityLabel("\(String(year)) Rewind")
        .accessibilityHint("Opens a look back on your year")
        .accessibilityAction(named: "Dismiss") { dismiss() }
    }

    private func swipeAway(to side: CGFloat) {
        swiped = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            offset = side * (width + 40)
        } completion: {
            dismiss()
        }
    }
}

/// A free account's Rewind: the year's few plain counts (worked out on the device from its
/// entries, as the Rewind is), what the full one holds, and the way to PRO.
struct RewindTeaser: View {
    let year: Int
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rewind: Rewind?
    @State private var error: String?
    @State private var showingPlan = false

    private var opensPlan: Bool { model.me?.appleAccountToken != nil }
    private var tone: Tone { .paper }

    var body: some View {
        // PlanView is pushed here, not a sheet over this cover: a sheet on a cover closed itself
        // as it opened (Mac sim, 3 of 3).
        NavigationStack {
            page
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showingPlan) { PlanView() }
        }
    }

    private var page: some View {
        ZStack {
            tone.background.ignoresSafeArea()
            GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text("\(String(year)) Rewind")
                        .font(.custom("InstrumentSerif-Regular", size: 54))
                    if let rewind {
                        counts(rewind)
                        locked
                        unlock
                    } else if let error {
                        Text(error)
                            .foregroundStyle(tone.text.opacity(0.7))
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                }
                .foregroundStyle(tone.text)
                .padding(.horizontal, 28)
                .padding(.vertical, 56)
                .frame(maxWidth: 560, alignment: .leading)
                // Centred up and down when it's shorter than the screen.
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                appIcon("slab-close")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(tone.text)
                    .frame(width: 40, height: 40)
                    .background(tone.text.opacity(0.12), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .padding(.trailing, 16)
            .padding(.top, 8)
        }
        .environment(\.colorScheme, .light)
        .statusBarHidden()
        .task { await load() }
    }

    /// Entries, words, the biggest month and the favorite day: two by two.
    private func counts(_ rewind: Rewind) -> some View {
        var items: [(value: String, label: String)] = [
            (rewind.entries.count.formatted(), rewind.entries.count == 1 ? "entry" : "entries"),
            (rewind.wordCount.formatted(), rewind.wordCount == 1 ? "word" : "words"),
        ]
        if let month = rewind.biggestMonth {
            // The month counted is the entries' (Gregorian) month, named in the reader's language.
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.locale = .current
            items.append((gregorian.monthSymbols[month.month - 1], "your biggest month"))
        }
        if let weekday = rewind.busiestWeekday { items.append((weekday.name, "your favorite day to write")) }
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], alignment: .leading, spacing: 20) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text(items[index].value)
                        .font(.custom("InstrumentSerif-Regular", size: 34))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(items[index].label)
                        .font(.subheadline)
                        .foregroundStyle(tone.text.opacity(0.65))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// What the full Rewind has, each behind a lock.
    private var locked: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("In your full Rewind")
                .font(.footnote.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(tone.text.opacity(0.6))
            ForEach(["The people and places you wrote about", "Your photos and songs of the year",
                     "Your hashtags and milestones", "The line that sums up your year"], id: \.self) { line in
                HStack(spacing: 10) {
                    appIcon("slab-lock")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 15, height: 15)
                        .foregroundStyle(Color(red: 0x5C / 255, green: 0x66 / 255, blue: 0x54 / 255))
                    Text(line)
                        .font(.callout)
                }
            }
        }
    }

    @ViewBuilder
    private var unlock: some View {
        if opensPlan {
            Button { showingPlan = true } label: {
                Text("Unlock Your Full Rewind")
                    .frame(maxWidth: .infinity)
            }
            .filledButtonStyle()
            .buttonBorderShape(.capsule)
            .accessibilityHint("Opens your plan, to upgrade.")
        } else {
            Text("Your full Rewind comes with Dabble Me PRO.")
                .font(.callout)
                .foregroundStyle(tone.text.opacity(0.7))
        }
    }

    private func load() async {
        guard rewind == nil else { return }
        do {
            let summaries = try await model.entries(year: year)
            let year = year
            let ownName = model.me?.firstName
            let built = await Task.detached(priority: .userInitiated) {
                Rewind.build(year: year, summaries: summaries, ownName: ownName, tagDates: [])
            }.value
            // (Today's card asks for as many; a link can name any year.)
            guard built.entries.count >= RewindSeason.minimumEntries else {
                error = "There aren't enough entries in \(String(year)) for a Rewind yet."
                return
            }
            rewind = built
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A year as dots, a week to a column (Sunday at the top), in the color around it: a written day
/// solid, one gone by unwritten faint, and days still to come fainter still. Drawn in one canvas
/// (366 views would be a lot for a card), as wide as it's given.
private struct YearStrip: View {
    let year: Int
    let days: Set<String>
    let through: JournalDay

    /// Day of the week of January 1 (0 is Sunday), and the year's length.
    private var lead: Int {
        let y = year - 1
        return ((y + y / 4 - y / 100 + y / 400 + 1) % 7 + 7) % 7
    }
    private var length: Int { (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 366 : 365 }
    private var columns: Int { (lead + length + 6) / 7 }

    var body: some View {
        Canvas { context, size in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { return }
            let pitch = size.width / CGFloat(columns)
            let dot = pitch * 0.78
            for index in 0..<length {
                guard let date = calendar.date(byAdding: .day, value: index, to: start) else { continue }
                let day = JournalDay(localDate: date, calendar: calendar)
                let slot = index + lead
                let rect = CGRect(x: CGFloat(slot / 7) * pitch + (pitch - dot) / 2,
                                  y: CGFloat(slot % 7) * pitch + (pitch - dot) / 2, width: dot, height: dot)
                let opacity = days.contains(day.iso) ? 1 : day > through ? 0.08 : 0.22
                context.fill(Path(ellipseIn: rect), with: .color(Color("OnAccent").opacity(opacity)))
            }
        }
        .aspectRatio(CGFloat(columns) / 7, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
