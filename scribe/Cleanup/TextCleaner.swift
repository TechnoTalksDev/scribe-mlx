import Foundation

/// Rewrites raw dictation into clean text. `MLXTextCleaner` is the real one; tests use fakes.
protocol TextCleaner: Sendable {
    func load(modelDirectory: URL) async throws
    /// Returns the model's raw output. Callers validate it with `CleanupPrompt.validate`.
    func clean(_ text: String, systemPrompt: String) async throws -> String
    func unload() async
}

enum CleanupError: LocalizedError {
    case notLoaded, timedOut

    var errorDescription: String? {
        switch self {
        case .notLoaded: "Cleanup model isn't loaded"
        case .timedOut: "Cleanup took too long"
        }
    }
}
