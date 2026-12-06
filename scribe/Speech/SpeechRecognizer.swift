import Foundation

/// Turns 16 kHz mono Float32 samples into text. `WhisperEngine` is the real one; tests use fakes.
protocol SpeechRecognizer: Sendable {
    /// Loads the model if it isn't loaded already. Cheap when `modelURL` is already loaded.
    func load(modelURL: URL, vadModelURL: URL?) async throws
    func transcribe(_ samples: [Float]) async throws -> String
    func unload() async
}

enum SpeechError: LocalizedError {
    case modelLoadFailed(String)
    case notLoaded
    case inferenceFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let name): "Couldn't load speech model \(name)"
        case .notLoaded: "Speech model isn't loaded"
        case .inferenceFailed(let code): "Transcription failed (code \(code))"
        }
    }
}

/// Removes things Whisper emits for non-speech, like "[BLANK_AUDIO]" or "(music)".
nonisolated enum TranscriptFilter {
    /// Phrases Whisper is known to invent on silence; dropped only when the whole clip is quiet.
    static let silenceHallucinations: Set<String> = [
        "thank you.", "thank you", "thanks for watching!", "thanks for watching.", "you", "bye.", ".",
    ]

    static func clean(_ text: String, clipWasQuiet: Bool) -> String {
        let stripped = text
            .replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clipWasQuiet && silenceHallucinations.contains(stripped.lowercased()) { return "" }
        return stripped
    }
}
