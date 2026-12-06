import Foundation
import Observation
import os

/// Owns every component and runs the dictation session. Created once by `ScribeApp`.
@MainActor @Observable
final class AppCoordinator {
    let settings: SettingsStore
    let models: ModelStore
    let permissions = Permissions()
    let speech: WhisperEngine
    @ObservationIgnored let audio = AudioCapture()
    @ObservationIgnored let hotkey = HotkeyMonitor()

    private(set) var isKeyDown = false
    private(set) var level: Float = 0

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
        audio.onLevel = { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        hotkey.onEvent = { [weak self] event in self?.handle(event) }
        if !Self.isRunningTests { startHotkey() }
    }

    /// Unit tests run inside the app; they must not install event taps or trigger permission prompts.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Starts the event tap; if Input Monitoring isn't granted yet, the tap is retried when Settings refreshes permissions.
    func startHotkey() {
        hotkey.hotkey = settings.hotkey
        hotkey.start()
    }

    private func handle(_ event: HotkeyMonitor.Event) {
        switch event {
        case .pressed:
            isKeyDown = true
            do { try audio.start() } catch { Log.audio.error("Audio start failed: \(error.localizedDescription, privacy: .public)") }
        case .released, .cancelled:
            isKeyDown = false
            audio.stop()
        }
    }
}
