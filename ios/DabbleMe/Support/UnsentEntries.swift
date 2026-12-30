import Foundation
import Network
import Observation
import UIKit

/// The entries saved on this iPhone and still to be sent, for the account signed in, and the
/// sending of them: when the connection's back, when the app comes forward, and now and then while
/// it's open. One at a time, oldest first, so a day written in two goes reads in order.
@MainActor
@Observable
final class UnsentEntries {
    enum Outcome {
        /// The server has it (with its answer, unless the entry has since been deleted there).
        case sent(EntryEnvelope?)
        /// Kept here, to be sent later.
        case waiting
        /// The server won't take it as it is.
        case refused(String)
        /// Kept, changed to match what's on dabble.me now, for the writer to look over.
        case needsLook(UnsentEntry)
    }

    static let shared = UnsentEntries()

    private(set) var items: [UnsentEntry] = []
    private(set) var sendingID: UUID?
    /// Whether there's a connection, as far as iOS knows.
    private(set) var isOnline = true
    /// Sends one, and gets an entry as it is on dabble.me (set by `AppModel`).
    @ObservationIgnored var deliver: (@MainActor (UnsentEntry, [PreparedPhoto], @escaping @MainActor (Int) -> Void) async throws -> EntryEnvelope)?
    @ObservationIgnored var fetch: (@MainActor (Int) async throws -> EntryDetail)?
    /// The connection came back.
    @ObservationIgnored var cameOnline: (@MainActor () -> Void)?

    @ObservationIgnored private let root: URL
    @ObservationIgnored private(set) var accountID: Int?
    /// Counts sign-outs: a send still under way then writes nothing back.
    @ObservationIgnored private var signOuts = 0
    /// The last failed send got as far as the server, so others may do better.
    @ObservationIgnored private var reachedServer = false
    @ObservationIgnored private var files: UnsentFiles?
    /// Every file has been read (they can't be while the phone's locked).
    @ObservationIgnored private var isComplete = true
    /// Open in the composer: not sent meanwhile.
    @ObservationIgnored private var held: Set<UUID> = []
    @ObservationIgnored private var isSendingAll = false
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var monitor: NWPathMonitor?

    init(root: URL = UnsentFiles.root) {
        self.root = root
    }

    // MARK: - Whose they are

    /// The signed-in account's, from its folder.
    func use(accountID: Int) {
        if accountID != self.accountID {
            self.accountID = accountID
            files = UnsentFiles(accountID: accountID, root: root)
            items = []
            held = []
            isComplete = false
        }
        reloadIfNeeded()
    }

    /// Signed out by the server: they stay on the phone, for when the same account is back.
    func leave() {
        retry?.cancel()
        accountID = nil
        files = nil
        items = []
        held = []
        isComplete = true
    }

    /// Signing out: this account's go for good (Sign Out says so first).
    func removeAll() {
        files?.removeAll()
        signOuts += 1
        leave()
    }

    private func reloadIfNeeded() {
        guard !isComplete, let files else { return }
        let loaded = files.load()
        // (Not over one that's changed since: what's in memory is the newer.)
        items += loaded.items.filter { item in !items.contains { $0.id == item.id } }
        items.sort { $0.savedAt < $1.savedAt }
        isComplete = loaded.isComplete
    }

    // MARK: - Keeping

    /// Keeps it on the phone. False when it couldn't be (signed out, or no room left).
    func keep(_ item: UnsentEntry, photos: [(name: String, photo: PreparedPhoto)]? = nil, dropsOthers: Bool = true) -> Bool {
        guard let files, (try? files.save(item, photos: photos, dropsOthers: dropsOthers)) != nil else { return false }
        put(item)
        return true
    }

    func remove(_ id: UUID) {
        files?.remove(id)
        items.removeAll { $0.id == id }
        held.remove(id)
    }

    /// Those that could be read (one that's gone from the disk is left out).
    func photos(of item: UnsentEntry) -> [(name: String, photo: PreparedPhoto)] {
        item.photos.compactMap { name in
            var one = item
            one.photos = [name]
            return try? files?.photos(of: one).first
        }
    }

    private func put(_ item: UnsentEntry) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
    }

    // MARK: - Looking

    /// First in Sign Out's question, when there's something to lose by it.
    var signOutWarning: String {
        switch items.count {
        case 0: ""
        case 1: "1 entry saved on this iPhone hasn't been sent to Dabble Me yet. Signing out deletes it.\n\n"
        default: "\(items.count) entries saved on this iPhone haven't been sent to Dabble Me yet. Signing out deletes them.\n\n"
        }
    }

    /// An entry's edit still to be sent.
    func edit(of entryID: Int) -> UnsentEntry? { items.last { $0.entryID == entryID } }

    /// A new entry for a day, still to be sent.
    func newEntry(on date: String) -> UnsentEntry? { items.last { $0.isNew && $0.date == date } }

    /// Days with a new entry waiting.
    var days: Set<String> { Set(items.filter(\.isNew).map(\.date)) }

    /// The rows that say one's waiting: new entries, and edits with something to sort out. (An edit
    /// that's only waiting shows as the entry itself.)
    var listed: [UnsentEntry] { items.filter { $0.isNew || $0.problem != nil } }

    /// Opens it in the composer, which keeps it from being sent. False when it's being sent.
    func hold(_ id: UUID) -> Bool {
        guard sendingID != id, let item = items.first(where: { $0.id == id }), item.canEdit else { return false }
        held.insert(id)
        return true
    }

    func release(_ id: UUID) {
        guard held.remove(id) != nil else { return }
        sendSoon()
    }

    // MARK: - Sending

    /// Watches the connection, from the app's start.
    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            Task { @MainActor in self?.connectionChanged(isOnline) }
        }
        monitor.start(queue: .global(qos: .utility))
        self.monitor = monitor
    }

    private func connectionChanged(_ online: Bool) {
        let cameBack = online && !isOnline
        isOnline = online
        guard cameBack else { return }
        retries = 0
        sendSoon()
        cameOnline?()
    }

    func sendSoon() {
        Task { await sendAll() }
    }

    func sendAll() async {
        reloadIfNeeded()
        guard !isSendingAll, items.contains(where: isReady) else { return }
        isSendingAll = true
        defer { isSendingAll = false }
        retry?.cancel()
        var leftSome = false
        for id in items.map(\.id) {
            guard let item = items.first(where: { $0.id == id }), isReady(item) else { continue }
            // One the server fails on doesn't hold up the rest. No connection does.
            if case .waiting = await send(id, mayGo: { !self.held.contains(id) }) {
                leftSome = true
                if !reachedServer { break }
            }
        }
        if leftSome { retryLater() } else { retries = 0 }
    }

    private func isReady(_ item: UnsentEntry) -> Bool { item.problem == nil && !held.contains(item.id) && earlier(than: item) == nil }

    /// An older one this has to wait for: an edit of the same entry, or a new entry for the same day.
    private func earlier(than item: UnsentEntry) -> UnsentEntry? {
        items.prefix { $0.id != item.id }.first {
            item.isNew ? ($0.isNew && $0.date == item.date && $0.problem == nil) : $0.entryID == item.entryID
        }
    }

    /// Tries again in half a minute, then less and less often, up to every ten.
    private func retryLater() {
        retry?.cancel()
        let delay = min(30 * pow(2, Double(retries)), 600)
        retries += 1
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.sendAll()
        }
    }

    /// Sends one, for someone waiting to see it done: past `patience` it's `waiting`, and goes on
    /// being sent without them.
    func send(_ id: UUID, patience: Duration, onProgress: @escaping @MainActor (Int) -> Void) async -> Outcome {
        let answer = Answer()
        Task {
            // In order: an earlier edit of the same entry goes first, or neither does.
            while let item = items.first(where: { $0.id == id }), let first = earlier(than: item) {
                guard first.problem == nil, !held.contains(first.id),
                      case .sent = await send(first.id, mayGo: { !self.held.contains(first.id) }) else {
                    retryLater()
                    answer.outcome = .waiting
                    return
                }
            }
            // (Once nobody's waiting for it, opening it again keeps it here.)
            let outcome = await send(id, mayGo: { !answer.gaveUp || !self.held.contains(id) }, onProgress: onProgress)
            if case .waiting = outcome { retryLater() }
            answer.outcome = outcome
        }
        let start = ContinuousClock.now
        while answer.outcome == nil, ContinuousClock.now - start < patience { try? await Task.sleep(for: .milliseconds(50)) }
        answer.gaveUp = answer.outcome == nil
        return answer.outcome ?? .waiting
    }

    /// Sends one now. Whatever happens it's either on dabble.me or still kept here, but for
    /// `refused`, where it stays with the reason on it.
    /// `mayGo` is asked once its turn comes.
    func send(_ id: UUID, mayGo: @MainActor () -> Bool = { true }, onProgress: @escaping @MainActor (Int) -> Void = { _ in }) async -> Outcome {
        while sendingID != nil { try? await Task.sleep(for: .milliseconds(100)) }
        reachedServer = false
        guard let deliver, let fetch, let files, mayGo() else { return .waiting }
        guard var item = items.first(where: { $0.id == id }) else { return .sent(nil) } // it went meanwhile
        sendingID = id
        // Leaving the app right after Save: iOS gives it a little longer.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Send entry")
        defer {
            sendingID = nil
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
        let signOuts = signOuts
        /// Kept in the folder it came from (unless signing out has deleted that), and here if
        /// that's still whose turn it is. False when it couldn't be written.
        @discardableResult
        func update(_ change: (inout UnsentEntry) -> Void) -> Bool {
            change(&item)
            guard signOuts == self.signOuts else { return false }
            let isSaved = (try? files.save(item)) != nil
            if self.files?.directory == files.directory { put(item) }
            return isSaved
        }
        func finish() {
            guard signOuts == self.signOuts else { return }
            files.remove(id)
            if self.files?.directory == files.directory { items.removeAll { $0.id == id } }
        }
        // Twice more at most: the entry changing under each try would be a strange day.
        for _ in 0..<3 {
            // Another account's turn since: it waits for its own.
            guard self.files?.directory == files.directory else { return .waiting }
            let mayAlreadyHave = item.mayHaveArrived
            do {
                let photos = try files.photos(of: item).map(\.photo)
                // Said before it goes, not after: the app may not be there for the answer.
                // (Can't be said, with the phone locked: it goes another time.)
                guard update({ $0.mayHaveArrived = true }) else {
                    update { $0.mayHaveArrived = mayAlreadyHave }
                    return .waiting
                }
                let envelope = try await deliver(item, photos, onProgress)
                finish()
                return .sent(envelope)
            } catch let error as APIError where error.code == "already_saved" {
                finish()
                return .sent(nil)
            } catch let error as APIError where error.code == "changed" {
                guard let entryID = item.entryID, let current = try? await fetch(entryID) else {
                    update { $0.mayHaveArrived = mayAlreadyHave }
                    return .waiting
                }
                update {
                    $0 = $0.rebased(on: current)
                    $0.mayHaveArrived = false
                }
                if item.problem != nil { return .needsLook(item) }
            } catch let error as APIError where error.isNotFound && item.entryID != nil {
                update {
                    $0 = $0.withoutItsEntry()
                    $0.mayHaveArrived = false
                }
                return .needsLook(item)
            } catch {
                let failure = Failure(error)
                if case APIError.server(let status, _, _) = error, status != 429 { reachedServer = true }
                update {
                    $0.mayHaveArrived = failure.mayHaveArrived || (mayAlreadyHave && !failure.saysItDidNot)
                    if !failure.waits { $0.problem = error.localizedDescription }
                }
                return failure.waits ? .waiting : .refused(error.localizedDescription)
            }
        }
        return .waiting
    }

    @MainActor
    private final class Answer {
        var outcome: Outcome?
        var gaveUp = false
    }

    /// What a failed send means for the entry.
    struct Failure: Equatable {
        /// Worth sending again as it is.
        var waits = true
        /// The server may have it.
        var mayHaveArrived = false
        /// The server's answer says it doesn't (it looks for an earlier save before anything else,
        /// but for whether the account may do this at all).
        var saysItDidNot = false

        init(_ error: Error) {
            switch error {
            case APIError.unanswered, APIError.decoding, is CancellationError:
                mayHaveArrived = true
            case APIError.server(let status, let code, _):
                if status >= 500 || status == 408 {
                    mayHaveArrived = true
                } else if status != 429, code != "try_again" {
                    waits = false
                    saysItDidNot = status != 403
                }
            case let error as CocoaError where error.code == .fileReadNoSuchFile:
                waits = false
            default:
                break // nothing was sent
            }
        }
    }
}
