import Foundation

/// One downloadable model. Whisper ids are names like "small.en"; LLM ids are Hugging Face repo ids.
nonisolated struct CatalogModel: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case whisper, llm }

    var id: String
    var name: String
    var approxMB: Int
    var note: String
    var kind: Kind = .whisper

    private enum CodingKeys: String, CodingKey { case id, name, approxMB, note }

    /// A user-added LLM (from the "Add model" field), not in the bundled catalog.
    static func customLLM(_ repoID: String) -> CatalogModel {
        CatalogModel(id: repoID, name: repoID.components(separatedBy: "/").last ?? repoID,
                     approxMB: 0, note: "Added by you", kind: .llm)
    }
}

/// The list of models shown in Settings, read from the bundled catalog.json (edit that file to change it).
nonisolated struct ModelCatalog: Codable, Sendable {
    var whisper: [CatalogModel]
    var llm: [CatalogModel]
    var vadFile: String
    var defaultWhisper: String
    var defaultLLM: String

    static func decode(_ data: Data) throws -> ModelCatalog {
        var catalog = try JSONDecoder().decode(ModelCatalog.self, from: data)
        for i in catalog.llm.indices { catalog.llm[i].kind = .llm }
        return catalog
    }

    static let bundled: ModelCatalog = {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { fatalError("catalog.json missing from app bundle") }
        do { return try decode(data) } catch { fatalError("catalog.json is invalid: \(error)") }
    }()

    var all: [CatalogModel] { whisper + llm }
}
