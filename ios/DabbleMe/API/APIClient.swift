import Foundation

enum APIError: LocalizedError, Equatable {
    /// No usable tokens: the user must sign in again.
    case signedOut
    case server(status: Int, code: String, message: String)
    /// Nothing reached the server.
    case network(String)
    /// It was sent, and no answer came: the server may have done what was asked.
    case unanswered(String)
    case decoding

    var code: String? {
        if case .server(_, let code, _) = self { return code }
        return nil
    }

    var isNotFound: Bool {
        if case .server(404, _, _) = self { return true }
        return false
    }

    /// dabble.me couldn't be reached, or isn't answering: what's kept on the phone will do for now.
    static func isUnreachable(_ error: Error) -> Bool {
        switch error {
        case APIError.network, APIError.unanswered: true
        case APIError.server(let status, _, _): status >= 500
        default: error is URLError
        }
    }

    var errorDescription: String? {
        switch self {
        case .signedOut: "Your session ended. Please sign in again."
        case .server(_, _, let message): message
        case .network(let message), .unanswered(let message): message
        case .decoding: "Something unexpected came back from Dabble Me."
        }
    }
}

/// Thin client for /api/v1. Retries once after a token refresh on 401.
struct APIClient: Sendable {
    let tokens: TokenProvider
    var session: URLSession = Self.uncached
    /// Keeps no copy of what it fetches: the journal's words and photos stay out of the shared
    /// cache on disk, which outlives signing out.
    static let uncached: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
    /// How long a saved entry waits for its answer: after that it's kept and sent again.
    static let saveTimeout: TimeInterval = 25

    func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try decode(await send("GET", path, query: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }, body: nil))
    }

    /// For a query that repeats a name (Rails' `all[]=a&all[]=b`).
    func get<T: Decodable & Sendable>(_ path: String, queryItems: [URLQueryItem]) async throws -> T {
        try decode(await send("GET", path, query: queryItems, body: nil))
    }

    func post<T: Decodable & Sendable>(_ path: String, _ body: some Encodable & Sendable, timeout: TimeInterval? = nil) async throws -> T {
        try decode(await send("POST", path, body: try encode(body), timeout: timeout))
    }

    /// A body already encoded, for JSON whose keys must stay as they are (WebAuthn's).
    func post<T: Decodable & Sendable>(_ path: String, json body: Data) async throws -> T {
        try decode(await send("POST", path, body: body))
    }

    func patch<T: Decodable & Sendable>(_ path: String, _ body: some Encodable & Sendable, timeout: TimeInterval? = nil) async throws -> T {
        try decode(await send("PATCH", path, body: try encode(body), timeout: timeout))
    }

    func delete(_ path: String) async throws {
        _ = try await send("DELETE", path, body: nil)
    }

    /// PUTs photo bytes straight to the presigned S3 URL from /api/v1/image_uploads.
    func upload(_ data: Data, to target: ImageUpload) async throws {
        var request = URLRequest(url: target.uploadUrl)
        request.httpMethod = target.uploadMethod
        target.uploadHeaders.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.timeoutInterval = 120
        let response: URLResponse
        do {
            (_, response) = try await session.upload(for: request, from: data)
        } catch {
            throw APIError.network("The photo didn't upload. Check your connection and try again.")
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIError.network("The photo didn't upload. Please try again.")
        }
    }

    /// Uploads photos straight to S3 in parallel (presigned by /api/v1/image_uploads) and returns
    /// their keys for the entry request. `onProgress` reports how many have finished.
    func uploadPhotos(_ photos: [PreparedPhoto], onProgress: @escaping @MainActor (Int) -> Void = { _ in }) async throws -> [String] {
        guard !photos.isEmpty else { return [] }
        let batch: ImageUploadBatch = try await post(
            "api/v1/image_uploads",
            ImageUploadRequest(photos: photos.map { .init(filename: $0.filename, contentType: $0.contentType) })
        )
        guard batch.uploads.count == photos.count else { throw APIError.decoding }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for (photo, target) in zip(photos, batch.uploads) {
                group.addTask { try await upload(photo.data, to: target) }
            }
            var finished = 0
            for try await _ in group {
                finished += 1
                await onProgress(finished)
            }
        }
        return batch.uploads.map(\.uploadedImageKey)
    }

    // MARK: - Plumbing

    private func send(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data?, timeout: TimeInterval? = nil,
                      retrying: Bool = false, startedIn: Int? = nil) async throws -> Data {
        // One sign-in's request is never sent with the next one's token, nor its answer shown to them.
        let session = if let startedIn { startedIn } else { await tokens.session }
        var components = URLComponents(url: AppConfig.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        #if DEBUG
        // UI tests: -DabbleDebugOffline YES, as if there were no connection.
        if UserDefaults.standard.bool(forKey: "DabbleDebugOffline") { throw APIError.network(Self.unreachable) }
        #endif
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let token = try await tokens.accessToken()
        guard await tokens.session == session else { throw APIError.signedOut }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(AppConfig.deviceFamily, forHTTPHeaderField: "X-Dabble-Device")
        // The phone's own zone, so "today" (Today, the widget, reminders, Stats, a new entry's
        // date) is the phone's date wherever it is. The Email tab's zone stays as it's set.
        request.setValue(TimeZone.autoupdatingCurrent.identifier, forHTTPHeaderField: "X-Time-Zone")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        #if DEBUG
        // UI tests: -DabbleDebugSlowWrites <ms> slows saves like a poor connection, so quick
        // changes overlap requests still in flight.
        let slowWrites = UserDefaults.standard.integer(forKey: "DabbleDebugSlowWrites")
        if slowWrites > 0, method != "GET" { try await Task.sleep(for: .milliseconds(slowWrites)) }
        #endif

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await self.session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where Self.neverSent.contains(error.code) {
            throw APIError.network(Self.unreachable)
        } catch {
            throw APIError.unanswered(Self.unreachable)
        }

        // (Cancelled, not signed out: it may have done what it asked.)
        guard await tokens.session == session else { throw CancellationError() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 {
            guard !retrying else { throw APIError.signedOut }
            _ = try await tokens.refresh()
            return try await send(method, path, query: query, body: body, timeout: timeout, retrying: true, startedIn: session)
        }
        guard (200..<300).contains(status) else {
            let body = try? Self.decoder.decode(APIErrorBody.self, from: data)
            let message = body?.details?.first ?? body?.message ?? "Something went wrong (\(status))."
            throw APIError.server(status: status, code: body?.error ?? "http_\(status)", message: message)
        }
        return data
    }

    private static let unreachable = "Couldn't reach Dabble Me. Check your connection and try again."
    /// Failures from before a request leaves the phone. Any other (a timeout, a connection
    /// lost) can come after the server has it.
    private static let neverSent: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed,
        .internationalRoamingOff, .callIsActive, .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection,
    ]

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    private func encode(_ body: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(body)
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}
