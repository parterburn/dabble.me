import Foundation
import UIKit

/// A moment picked from Apple's Journaling Suggestions ("Moments from your iPhone", in the
/// composer's Writing ideas), reduced to what an entry takes from it: its title as a heading,
/// a line of text for each place, workout, song, person and so on (every plan), and its photos
/// (PRO, like any photo). Apple's own types stay in `MomentPicker`; this is plain values, so
/// the text can be tested where the framework isn't (the simulator has none).
struct Moment: Equatable, Sendable {
    var title: String
    var places: [Place] = []
    var workouts: [Workout] = []
    var songs: [Track] = []
    var podcasts: [Track] = []
    /// Other listening (an audiobook, a song in another app).
    var media: [Track] = []
    var people: [String] = []
    /// "Pleasant", "Very unpleasant"… from a State of Mind logged in Health.
    var feelings: [String] = []
    var steps: Int?
    var events: [String] = []
    /// Apple's own questions to write about: added like the composer's prompts.
    var reflections: [String] = []
    /// The photos, already read and prepared (Apple's files only last as long as the picker's
    /// answer). Only filled when the account can add photos.
    var photos: [PreparedPhoto] = []
    /// How many photos the moment had, kept or not: a free account is told photos are PRO.
    var photoCount = 0
    /// When it happened (a trip can run over several days). Some moments have none.
    var when: DateInterval?

    struct Place: Equatable, Sendable {
        var place: String?
        var city: String?
        var latitude: Double?
        var longitude: Double?
        /// Apple Maps' Place ID for it ("I521E602783BA9605"), from iOS 26.
        var placeID: String?
    }

    struct Workout: Equatable, Sendable {
        var name: String?
        var meters: Double?
        var seconds: TimeInterval?
    }

    struct Track: Equatable, Sendable {
        var title: String?
        var by: String?
        /// The album, when Apple gives one: not shown, but it helps find a song with no artist
        /// (music played in another app often comes with only a title).
        var album: String? = nil
        /// Where it can be played: a song's Spotify link, a podcast episode's Apple Podcasts one.
        /// (Apple gives neither: each is looked up, `MomentLinks`.)
        var link: URL?

        /// Music played in another app (Spotify) can come with no artist and the artist in the
        /// title instead: "How Have We Never · Steve Moakler". Split there, at the last dot, so
        /// it reads (and is looked up) like any other song.
        func withCreditSplit() -> Track {
            guard by.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? true, let title else { return self }
            let marks = [" · ", " • "]
            guard let cut = marks.compactMap({ title.range(of: $0, options: .backwards) }).max(by: { $0.lowerBound < $1.lowerBound }) else { return self }
            let song = title[..<cut.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = title[cut.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !song.isEmpty, !artist.isEmpty else { return self }
            var split = self
            split.title = song
            split.by = artist
            return split
        }
    }

    /// A line of the moment in the entry, its words linked when there's somewhere to go: the
    /// place in Apple Maps, the song on Spotify, the episode in Apple Podcasts.
    struct Line: Equatable, Sendable {
        var text: String
        var link: URL?

        /// How much of `text` (UTF-16) is its mark and the space after it ("🎶 "), which stays
        /// out of the link: only the words are.
        var markLength: Int {
            guard let space = text.firstIndex(of: " "), text[..<space].unicodeScalars.contains(where: \.properties.isEmojiPresentation) else { return 0 }
            return text[...space].utf16.count
        }
    }

    /// Journaling Suggestions is iPhone-only, and the simulator has no framework for it. Neither
    /// does a Mac running the iPad app (the framework is weak-linked so the app still opens there:
    /// nothing from it may be touched unless this is true).
    @MainActor static var isAvailable: Bool {
        #if canImport(JournalingSuggestions)
        return UIDevice.current.userInterfaceIdiom == .phone && !ProcessInfo.processInfo.isiOSAppOnMac
        #else
        return false
        #endif
    }

    /// The day the moment is from, when it isn't `entryDay`'s: the composer then asks which
    /// day it goes on. A moment over several days is any of them's (its first day is offered).
    func day(otherThan entryDay: Date, calendar: Calendar = .current) -> Date? {
        guard let when else { return nil }
        let first = calendar.startOfDay(for: when.start)
        // (The end is where the moment stops: one ending at midnight is the day before's.)
        let last = calendar.startOfDay(for: when.duration > 0 ? when.end.addingTimeInterval(-1) : when.start)
        let entry = calendar.startOfDay(for: entryDay)
        return entry >= first && entry <= last ? nil : first
    }

    /// The moment's title, unless it says nothing the lines below it don't. A reflection's title
    /// is only its kind ("Creativity Reflection"): its question goes in on its own.
    var heading: String? {
        guard reflections.isEmpty else { return nil }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    /// One line per thing, in the order a day is remembered: where, what was done, who with,
    /// what was playing, how it felt. Repeats (an item offered two ways) go in once.
    func lines(locale: Locale = .current) -> [String] {
        linkedLines(locale: locale).map(\.text)
    }

    /// `lines`, each with its link where it has one.
    func linkedLines(locale: Locale = .current) -> [Line] {
        var linked: [Line] = []
        for place in places {
            let parts = [place.place, place.city].compactMap(\.self).map(Self.trimmed).filter { !$0.isEmpty }
            let named = parts.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if !named.isEmpty { linked.append(Line(text: "📍 " + named.joined(separator: ", "), link: Self.mapsLink(for: place, named: named.joined(separator: ", ")))) }
        }
        var lines: [String] = []
        for workout in workouts {
            var parts = [workout.name.map(Self.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? "Workout"]
            if let meters = workout.meters, meters > 0 {
                parts.append(Measurement(value: meters, unit: UnitLength.meters)
                    .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(locale)))
            }
            if let seconds = workout.seconds, seconds >= 60 {
                parts.append(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale)))
            }
            lines.append("🏃 " + parts.joined(separator: " · "))
        }
        if let steps, steps > 0 {
            lines.append("👣 \(steps.formatted(.number.locale(locale))) steps")
        }
        let people = people.map(Self.trimmed).filter { !$0.isEmpty }
        if !people.isEmpty {
            lines.append("👥 With " + people.formatted(.list(type: .and).locale(locale)))
        }
        for event in events.map(Self.trimmed) where !event.isEmpty {
            lines.append("🎟️ " + event)
        }
        linked += lines.map { Line(text: $0) }
        for (mark, tracks) in [("🎶", songs), ("🎧", podcasts), ("🎵", media)] {
            for track in tracks {
                if let line = Self.line(mark, by: track.by, title: track.title) { linked.append(Line(text: line, link: track.link)) }
            }
        }
        for feeling in feelings.map(Self.trimmed) where !feeling.isEmpty {
            linked.append(Line(text: "💭 Felt " + feeling.lowercased()))
        }
        // A repeat goes in once, with the link if either has one.
        var kept: [Line] = []
        for line in linked {
            if let index = kept.firstIndex(where: { $0.text == line.text }) {
                if kept[index].link == nil { kept[index].link = line.link }
            } else {
                kept.append(line)
            }
        }
        return kept
    }

    /// The place's card in Apple Maps (which opens the web map where there's no Maps app): by
    /// Apple's Place ID when there is one, otherwise its spot on the map under the name it has
    /// in the entry. A place without either has no link.
    static func mapsLink(for place: Place, named name: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/place"
        if let id = place.placeID.map(trimmed), !id.isEmpty {
            components.queryItems = [URLQueryItem(name: "place-id", value: id)]
        } else if let latitude = place.latitude, let longitude = place.longitude,
                  (-90...90).contains(latitude), (-180...180).contains(longitude), latitude != 0 || longitude != 0 {
            components.queryItems = [URLQueryItem(name: "coordinate", value: String(format: "%.6f,%.6f", latitude, longitude)),
                                     URLQueryItem(name: "name", value: name)]
        } else {
            return nil
        }
        // (A "+" left as it is would read as a space.)
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    /// "Artist – Title", or whichever of the two there is.
    private static func line(_ mark: String, by: String?, title: String?) -> String? {
        let parts = [by, title].compactMap(\.self).map(trimmed).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : "\(mark) " + parts.joined(separator: " – ")
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
