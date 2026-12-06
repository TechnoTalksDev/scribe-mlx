import Foundation
import HuggingFace
import Observation
import os

/// Lists, downloads, verifies and deletes Whisper and LLM models in
/// ~/Library/Application Support/Scribe/Models/{whisper,llm}/.
@MainActor @Observable
final class ModelStore {
    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case ready
        case failed(String)
    }

    let catalog: ModelCatalog
    let baseDir: URL
    private(set) var states: [String: State] = [:]
    private(set) var customLLMs: [CatalogModel] = []
    private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let session: URLSession

    /// Confirms a freshly downloaded model actually loads. A failure deletes it and marks it corrupt.
    @ObservationIgnored var verify: (CatalogModel, URL) async throws -> Void = { _, _ in }
    /// Called after a model finishes downloading and verifying (used to select it).
    @ObservationIgnored var onReady: (CatalogModel) -> Void = { _ in }

    static let defaultBaseDir = URL.applicationSupportDirectory.appending(path: "Scribe/Models")

    init(catalog: ModelCatalog = .bundled, baseDir: URL = ModelStore.defaultBaseDir,
         session: URLSession = .shared, customLLMIDs: [String] = []) {
        self.catalog = catalog
        self.baseDir = baseDir
        self.session = session
        self.customLLMs = customLLMIDs.map(CatalogModel.customLLM)
        refresh()
    }

    var whisperDir: URL { baseDir.appending(path: "whisper") }
    var llmDir: URL { baseDir.appending(path: "llm") }
    var vadURL: URL { whisperDir.appending(path: catalog.vadFile) }
    var llmModels: [CatalogModel] { catalog.llm + customLLMs }

    func model(id: String) -> CatalogModel? { (catalog.all + customLLMs).first { $0.id == id } }

    func localURL(for model: CatalogModel) -> URL {
        switch model.kind {
        case .whisper: whisperDir.appending(path: "ggml-\(model.id).bin")
        case .llm: llmDir.appending(path: model.id.replacingOccurrences(of: "/", with: "--"))
        }
    }

    func state(of model: CatalogModel) -> State { states[model.id] ?? .notDownloaded }
    func isReady(_ model: CatalogModel) -> Bool { state(of: model) == .ready }

    /// Re-reads what's on disk. An LLM folder counts only once `.complete` is written after verification.
    func refresh() {
        let fm = FileManager.default
        for model in catalog.all + customLLMs where tasks[model.id] == nil {
            let url = localURL(for: model)
            let onDisk = model.kind == .whisper
                ? fm.fileExists(atPath: url.path)
                : fm.fileExists(atPath: url.appending(path: ".complete").path)
            if case .failed = states[model.id], !onDisk { continue }
            states[model.id] = onDisk ? .ready : .notDownloaded
        }
    }

    func addCustomLLM(_ repoID: String) -> CatalogModel {
        if let existing = model(id: repoID) { return existing }
        let model = CatalogModel.customLLM(repoID)
        customLLMs.append(model)
        states[model.id] = .notDownloaded
        return model
    }

    func removeCustomLLM(_ model: CatalogModel) {
        delete(model)
        customLLMs.removeAll { $0.id == model.id }
        states[model.id] = nil
    }

    func download(_ model: CatalogModel) {
        guard tasks[model.id] == nil, !isReady(model) else { return }
        states[model.id] = .downloading(0)
        tasks[model.id] = Task {
            do {
                try checkFreeSpace(for: model)
                let url = localURL(for: model)
                switch model.kind {
                case .whisper: try await downloadWhisper(model, to: url)
                case .llm: try await downloadLLM(model, to: url)
                }
                try Task.checkCancellation()
                do {
                    try await verify(model, url)
                } catch {
                    try? FileManager.default.removeItemIfExists(at: url)
                    throw ModelError.corrupt(model.name)
                }
                if model.kind == .llm {
                    FileManager.default.createFile(atPath: url.appending(path: ".complete").path, contents: nil)
                }
                tasks[model.id] = nil
                states[model.id] = .ready
                Log.models.info("Ready: \(model.id, privacy: .public)")
                onReady(model)
            } catch is CancellationError {
                tasks[model.id] = nil
                states[model.id] = .notDownloaded
            } catch let error as URLError where error.code == .cancelled {
                tasks[model.id] = nil
                states[model.id] = .notDownloaded
            } catch {
                tasks[model.id] = nil
                states[model.id] = .failed(error.localizedDescription)
                Log.models.error("Download failed for \(model.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Stops a download. Whisper downloads keep their `.part` file and resume next time.
    func cancel(_ model: CatalogModel) {
        tasks[model.id]?.cancel()
    }

    func delete(_ model: CatalogModel) {
        cancel(model)
        let url = localURL(for: model)
        try? FileManager.default.removeItemIfExists(at: url)
        try? FileManager.default.removeItemIfExists(at: url.appendingPathExtension("part"))
        states[model.id] = .notDownloaded
    }

    /// Total bytes used by everything in the Models folder.
    func diskUsage() -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: baseDir, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            total += Int64((try? url.resourceValues(forKeys: Set(keys)).totalFileAllocatedSize) ?? 0)
        }
        return total
    }

    // MARK: - Downloads

    private func downloadWhisper(_ model: CatalogModel, to url: URL) async throws {
        let base = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/"
        if !FileManager.default.fileExists(atPath: vadURL.path) {
            try await FileDownload.run(URL(string: "https://huggingface.co/ggml-org/whisper-vad/resolve/main/\(catalog.vadFile)")!,
                                       to: vadURL, session: session) { _ in }
        }
        try await FileDownload.run(URL(string: base + "ggml-\(model.id).bin")!, to: url, session: session) { fraction in
            Task { @MainActor in self.updateProgress(model, fraction) }
        }
    }

    private func downloadLLM(_ model: CatalogModel, to url: URL) async throws {
        guard let repo = Repo.ID(rawValue: model.id) else { throw ModelError.badRepoID(model.id) }
        // No Hugging Face cache: files go straight into our folder so Delete removes them completely.
        let hub = HubClient(cache: nil)
        _ = try await hub.downloadSnapshot(of: repo, to: url, matching: ["*.safetensors", "*.json", "*.jinja", "*.txt"]) { progress in
            self.updateProgress(model, progress.fractionCompleted)
        }
        guard FileManager.default.fileExists(atPath: url.appending(path: "config.json").path) else {
            throw ModelError.badRepoID(model.id)
        }
    }

    private func updateProgress(_ model: CatalogModel, _ fraction: Double) {
        if case .downloading = states[model.id] { states[model.id] = .downloading(fraction) }
    }

    private func checkFreeSpace(for model: CatalogModel) throws {
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let free = try baseDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage ?? .max
        let needed = Int64(model.approxMB) * 1_000_000 * 12 / 10 + 500_000_000  // 20% + 500 MB headroom
        if free < needed { throw ModelError.noSpace }
    }
}

enum ModelError: LocalizedError {
    case noSpace, corrupt(String), badRepoID(String)

    var errorDescription: String? {
        switch self {
        case .noSpace: "Not enough free disk space"
        case .corrupt(let name): "\(name) failed to load and was deleted (corrupt download?)"
        case .badRepoID(let id): "\(id) isn't a downloadable MLX model on Hugging Face"
        }
    }
}
