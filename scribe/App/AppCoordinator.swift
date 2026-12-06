import Foundation
import Observation

/// Owns every component and runs the dictation session. Created once by `ScribeApp`.
@MainActor @Observable
final class AppCoordinator {
    let settings: SettingsStore
    let models: ModelStore
    let speech: WhisperEngine

    init() {
        settings = SettingsStore()
        models = ModelStore(customLLMIDs: settings.customLLMIDs)
        speech = WhisperEngine()
        models.verify = { model, url in
            switch model.kind {
            case .whisper:
                let probe = WhisperEngine()  // separate context so a live session isn't disturbed
                try await probe.load(modelURL: url, vadModelURL: nil)
                await probe.unload()
            case .llm:
                break  // verified once MLXTextCleaner exists (Milestone 6)
            }
        }
    }
}
