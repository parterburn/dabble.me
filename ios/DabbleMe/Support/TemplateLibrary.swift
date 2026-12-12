import Foundation

/// A ready-made template from the library (GET /api/v1/entry_template_library), to add to the
/// writer's own in Settings → Entry Templates. `credit` names whose method it is, if anyone's.
struct LibraryTemplate: Decodable, Hashable, Identifiable, Sendable {
    var key: String
    var name: String
    var credit: String?
    var blurb: String
    var runs: [DocumentRun]

    var id: String { key }
}

private struct LibraryResponse: Decodable, Sendable {
    var templates: [LibraryTemplate]
}

/// The library, fetched once a launch (it changes only with the server).
@MainActor
enum TemplateLibrary {
    private static var cached: [LibraryTemplate]?

    static func load(_ model: AppModel) async -> [LibraryTemplate] {
        if let cached { return cached }
        guard let response: LibraryResponse = try? await model.api.get("api/v1/entry_template_library") else { return [] }
        cached = response.templates
        return response.templates
    }
}
