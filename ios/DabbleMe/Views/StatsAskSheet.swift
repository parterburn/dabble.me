import SwiftUI

/// Questions about Stats, after the overview: each one is read by Apple Intelligence into what to
/// count (or is a sample question that already says), then counted from every day with an entry
/// (`StatsLedger`), so the number is the real one. Nothing is saved: closing the sheet forgets it.
@MainActor
@Observable
final class StatsAsk: Identifiable {
    struct Turn: Identifiable, Equatable {
        let id = UUID()
        let question: String
        var answer: StatsAnswer?
        var failed: String?
        /// What it was read as, for reading a follow-up to it.
        var query: StatsQuestion?
    }

    private(set) var turns: [Turn] = []
    private(set) var isAnswering = false

    private let load: @MainActor () async throws -> StatsHistory
    private let hashtags: [String]
    private var ledger: StatsLedger?

    init(hashtags: [String], load: @escaping @MainActor () async throws -> StatsHistory) {
        self.hashtags = hashtags
        self.load = load
    }

    /// A sample question: already worked out, so no model's needed.
    func ask(_ sample: StatsSample) async {
        await answer(sample.text) { _, _ in sample.question }
    }

    func ask(_ raw: String) async {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // The last question that was understood (and its query), so follow-ups chain.
        let previous = turns.last { $0.query != nil }.map { (text: $0.question, query: $0.query!) }
        let overviewTags = hashtags
        // (The hashtags come from the whole journal, once it's loaded, even for the first question.)
        await answer(text) { ledger, today in
            let hashtags = Self.unique(Self.hashtags(in: ledger) + overviewTags)
            return try await StatsQuestionReader.read(text, previous: previous, hashtags: hashtags, today: today)
        }
    }

    private func answer(_ text: String, reading: (StatsLedger, JournalDay) async throws -> StatsQuestion) async {
        guard !isAnswering else { return }
        turns.append(Turn(question: text))
        let index = turns.count - 1
        isAnswering = true
        defer { isAnswering = false }
        do {
            let ledger = try await loadedLedger()
            let today = JournalDay(String(format: "%04d-%02d-%02d", ledger.today.year, ledger.today.month, ledger.today.day))
                ?? JournalDay(localDate: .now)
            let question = try await reading(ledger, today)
            turns[index].answer = ledger.answer(question)
            if question.measure != .unsupported { turns[index].query = question }
        } catch is CancellationError {
            turns.remove(at: index)
        } catch {
            turns[index].failed = error is JournalIntelligence.Failure
                ? "Apple Intelligence couldn't read that one just now. Try asking another way, or tap a question above."
                : "Couldn't load your entries to count. \(error.localizedDescription)"
        }
    }

    private func loadedLedger() async throws -> StatsLedger {
        if let ledger { return ledger }
        guard let loaded = StatsLedger(try await load()) else { throw URLError(.cannotParseResponse) }
        ledger = loaded
        return loaded
    }

    /// Every hashtag in the journal, most used first.
    private static func hashtags(in ledger: StatsLedger) -> [String] {
        var counts: [String: Int] = [:]
        for day in ledger.days { for tag in day.tags { counts[tag, default: 0] += 1 } }
        return counts.sorted { $0.value > $1.value }.map(\.key)
    }

    private static func unique(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.filter { seen.insert($0.lowercased()).inserted }
    }
}

/// The overview in full, then sample questions and a field to ask about the stats. Laid out like a
/// reflection's sheet.
struct StatsAskSheet: View {
    let overview: String
    let samples: [StatsSample]
    @State var ask: StatsAsk
    @State private var draft = ""
    /// Counts the questions sent: each gets a field of its own.
    @State private var field = 0
    @State private var detent = PresentationDetent.medium
    @FocusState private var typing: Bool

    init(overview: String, samples: [StatsSample], ask: StatsAsk) {
        self.overview = overview
        self.samples = samples
        _ask = State(initialValue: ask)
    }

    private var asked: Set<String> { Set(ask.turns.map(\.question)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Overview", icon: "slab-sparkles")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SheetCloseButton()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(overview)
                            .font(.system(.title3, design: .serif))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("StatsOverviewFull")
                        ForEach(ask.turns) { turn in
                            TurnView(turn: turn, isAnswering: ask.isAnswering && turn == ask.turns.last)
                                .id(turn.id)
                        }
                        let unasked = samples.filter { !asked.contains($0.text) }
                        if !unasked.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(ask.turns.isEmpty ? "Ask about your stats" : "More to ask")
                                    .font(.caption.weight(.semibold))
                                    .textCase(.uppercase)
                                    .foregroundStyle(.secondary)
                                ForEach(unasked) { sample in
                                    Button {
                                        typing = false
                                        Task { await ask.ask(sample) }
                                    } label: {
                                        Text(sample.text)
                                            .font(.subheadline.weight(.medium))
                                            .multilineTextAlignment(.leading)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(.tint.opacity(0.1), in: .rect(cornerRadius: 18))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.tint)
                                    .disabled(ask.isAnswering)
                                    .accessibilityIdentifier("StatsSampleQuestion")
                                }
                            }
                            .padding(.top, 4)
                        }
                        privacyNote
                            .id("bottom")
                    }
                    .padding(.bottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: ask.turns) {
                    guard let last = ask.turns.last?.id else { return }
                    withAnimation { proxy.scrollTo(last, anchor: .top) }
                }
            }
            askField
        }
        .padding([.horizontal, .top], 20)
        .padding(.bottom, 8)
        .presentationDragIndicator(.visible)
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: typing) { _, now in if now { withAnimation { detent = .large } } }
        .onChange(of: ask.turns.count) { withAnimation { detent = .large } }
    }

    /// Typed or said (the composer's mic, beside it).
    private var askField: some View {
        DictatedField(text: $draft, label: "Speak Your Question", into: "your question") {
            TextField("Ask about your stats…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .focused($typing)
                .id(field)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 20))
                .accessibilityIdentifier("StatsAskField")
                .onSubmit(send)
        } send: { isDictating in
            Button(action: send) {
                appIcon("slab-arrow-up")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .foregroundStyle(Color("OnAccent"))
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ask.isAnswering || isDictating)
            .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isDictating ? 0.4 : 1)
            .accessibilityLabel("Ask")
        }
    }

    private func send() {
        let text = draft
        let wasTyping = typing
        draft = ""
        // A fresh field (see ReflectionSheet.send: the keyboard can put sent words back).
        field += 1
        Task { @MainActor in
            if wasTyping { typing = true }
            try? await Task.sleep(for: .milliseconds(80))
            draft = ""
        }
        Task { await ask.ask(text) }
    }

    private var privacyNote: some View {
        HStack(spacing: 12) {
            appIcon("slab-lock")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
            Text("Counted on this device from your entries' dates, word counts and hashtags, not their words. Not saved.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .padding(.top, 8)
    }
}

/// A question (on the right, tinted) and its answer: the sentence with the number, how it was
/// counted, and the counts behind it as short bars.
private struct TurnView: View {
    let turn: StatsAsk.Turn
    let isAnswering: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(turn.question)
                .font(.body)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.tint.opacity(0.14), in: .rect(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
            if let answer = turn.answer {
                VStack(alignment: .leading, spacing: 8) {
                    Text(answer.text)
                        .font(.system(.title3, design: .serif))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("StatsAnswer")
                    if let detail = answer.detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if !answer.rows.isEmpty { CountRows(rows: answer.rows) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let failed = turn.failed {
                Text(failed)
                    .foregroundStyle(.secondary)
            } else if isAnswering {
                TypingDots()
                    .accessibilityLabel("Counting")
            }
        }
    }
}

/// The counts behind an answer, each with a bar for its share of the largest.
private struct CountRows: View {
    let rows: [StatsAnswer.Row]

    var body: some View {
        let largest = max(rows.map(\.count).max() ?? 1, 1)
        VStack(spacing: 6) {
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    Text(row.label)
                        .font(.footnote.weight(row.highlighted ? .semibold : .regular))
                        .frame(width: 120, alignment: .leading)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    GeometryReader { geometry in
                        Capsule()
                            .fill(row.highlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.35)))
                            .frame(width: max(4, geometry.size.width * CGFloat(row.count) / CGFloat(largest)))
                    }
                    .frame(height: 8)
                    Text(row.count.formatted())
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.label): \(row.count.formatted())")
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 12))
    }
}
