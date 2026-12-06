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

    let live = LiveTranscriber()

    private(set) var phase: SessionPhase = .idle {
        didSet { overlay?.setVisible(phase != .idle) }
    }
    @ObservationIgnored private var overlay: OverlayController?
    private(set) var level: Float = 0
    /// True while models are loading from disk at the start of a session.
    private(set) var isLoadingModels = false
    private(set) var finalText = ""

    @ObservationIgnored private var pressedAt = ContinuousClock.now
    @ObservationIgnored private var loadTask: Task<Void, Error>?
    @ObservationIgnored private var sessionTask: Task<Void, Never>?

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
        if !Self.isRunningTests {
            overlay = OverlayController(coordinator: self)
            startHotkey()
        }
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
        case .pressed: beginRecording()
        case .released: endRecording()
        case .cancelled: cancelRecording()
        }
    }

    // MARK: - Session

    private func beginRecording() {
        guard phase == .idle || phase == .done || { if case .message = phase { true } else { false } }() else { return }
        guard let whisper = models.model(id: settings.whisperModelID), models.isReady(whisper) else {
            show(.message("Download a speech model in Settings"))
            return
        }
        do {
            try audio.start()
        } catch {
            show(.message(AudioCapture.micAuthorized ? error.localizedDescription : "Grant Microphone access in Settings"))
            return
        }
        pressedAt = .now
        finalText = ""
        phase = .recording
        loadTask = loadModels(whisper: whisper)
        if liveTextEnabled {
            live.start(buffer: audio.buffer, recognizer: speech, interval: PowerState.liveInterval())
        }
    }

    private func endRecording() {
        guard phase == .recording else { return }
        let heldFor = ContinuousClock.now - pressedAt
        audio.stop()
        live.stop()
        guard heldFor >= .milliseconds(300) else {  // accidental tap
            phase = .idle
            return
        }
        let samples = audio.buffer.last()
        phase = .finalizing
        sessionTask = Task {
            do {
                try await loadTask?.value
                let raw = try await speech.transcribe(samples)
                finalText = TranscriptFilter.clean(raw, clipWasQuiet: AudioLevel.isQuiet(samples))
                show(.done)
            } catch {
                Log.app.error("Session failed: \(error.localizedDescription, privacy: .public)")
                show(.message(error.localizedDescription))
            }
        }
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        audio.stop()
        live.stop()
        audio.buffer.removeAll()
        phase = .idle
    }

    private var liveTextEnabled: Bool {
        switch settings.liveText {
        case .always: true
        case .never: false
        case .automatic: !PowerState.isLowPowerMode
        }
    }

    /// Loads the selected models if they aren't loaded yet; the overlay shows "Loading" meanwhile.
    private func loadModels(whisper: CatalogModel) -> Task<Void, Error> {
        let url = models.localURL(for: whisper)
        let vad = FileManager.default.fileExists(atPath: models.vadURL.path) ? models.vadURL : nil
        return Task {
            isLoadingModels = !(await speech.isLoaded)
            defer { isLoadingModels = false }
            try await speech.load(modelURL: url, vadModelURL: vad)
        }
    }

    /// Shows a final state briefly, then returns to idle.
    private func show(_ newPhase: SessionPhase) {
        phase = newPhase
        let delay: Duration = newPhase == .done ? .milliseconds(600) : .seconds(2)
        Task {
            try? await Task.sleep(for: delay)
            if phase == newPhase { phase = .idle }
        }
    }
}
