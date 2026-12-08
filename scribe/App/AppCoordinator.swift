import Foundation
import Observation
import os
import Aptabase
import Sparkle

/// Records audio. `AudioCapture` is the real one; tests use a fake.
protocol AudioSource: AnyObject {
    var buffer: RingBuffer { get }
    var onLevel: (@Sendable (Float) -> Void)? { get set }
    func start() throws
    func stop()
}

extension AudioCapture: AudioSource {}

/// Owns every component and runs the dictation session:
/// idle → recording → finalizing → cleaning → inserting → done → idle.
@MainActor @Observable
final class AppCoordinator {
    let settings: SettingsStore
    let models: ModelStore
    let stats: StatsStore
    let permissions = Permissions()
    let live = LiveTranscriber()
    @ObservationIgnored let speech: any SpeechRecognizer
    @ObservationIgnored let cleaner: any TextCleaner
    @ObservationIgnored let inserter: any TextInserting
    @ObservationIgnored let audio: any AudioSource
    @ObservationIgnored let hotkey = HotkeyMonitor()
    /// Checks the appcast in Info.plist (SUFeedURL) for updates; off in tests.
    @ObservationIgnored let updater: SPUStandardUpdaterController
    @ObservationIgnored private let updateWatcher: UpdateWatcher  // Sparkle holds its delegate weakly
    /// The newer version Sparkle last found, shown in the menu; nil when up to date or not checked yet.
    private(set) var availableUpdate: String?

    private(set) var phase: SessionPhase = .idle {
        didSet {
            overlay?.setVisible(phase != .idle)
            Log.app.info("Phase: \(String(describing: self.phase), privacy: .public)")
        }
    }
    private(set) var level: Float = 0
    /// True while models are loading from disk at the start of a session.
    private(set) var isLoadingModels = false
    /// The last model load failure, shown in the menu until a load succeeds.
    private(set) var modelLoadError: String?

    /// How long cleanup may take for a transcript of this many words before the raw text is pasted instead.
    /// Measured on Qwen3 4B: about 0.5 s + 30 ms per word, so this leaves ~1.7× headroom (212 words: 6.6 s of 11.6 s).
    @ObservationIgnored var cleanupTimeout: (Int) -> Duration = { words in .seconds(max(4, 1 + 0.05 * Double(words))) }
    @ObservationIgnored private var overlay: OverlayController?
    @ObservationIgnored private var pressedAt = ContinuousClock.now
    @ObservationIgnored private var loadTask: Task<Void, Error>?
    @ObservationIgnored private(set) var sessionTask: Task<Void, Never>?
    @ObservationIgnored private var unloadTask: Task<Void, Never>?
    /// True while the speech model is in memory; the menu shows it.
    private(set) var speechLoaded = false
    @ObservationIgnored private var cleanerLoaded = false
    /// When idle models will be unloaded; nil while dictating or when they never unload.
    private(set) var unloadAt: Date?

    /// Unit tests and `--eval-cleanup` run inside the app; they must not install event taps or show UI.
    static let isHeadless = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || CleanupEval.isRequested

    init(settings: SettingsStore = SettingsStore(),
         models: ModelStore? = nil,
         stats: StatsStore = StatsStore(),
         speech: any SpeechRecognizer = WhisperEngine(),
         cleaner: any TextCleaner = MLXTextCleaner(),
         inserter: (any TextInserting)? = nil,
         audio: any AudioSource = AudioCapture()) {
        self.settings = settings
        self.models = models ?? ModelStore(customLLMIDs: settings.customLLMIDs)
        self.stats = stats
        self.speech = speech
        self.cleaner = cleaner
        self.inserter = inserter ?? TextInserter()
        self.audio = audio
        let watcher = UpdateWatcher()
        updateWatcher = watcher
        updater = SPUStandardUpdaterController(startingUpdater: !Self.isHeadless, updaterDelegate: watcher, userDriverDelegate: nil)
        updateWatcher.onChange = { [weak self] version in self?.availableUpdate = version }

        self.models.verify = { model, url in
            // Load into a separate instance so a live session isn't disturbed.
            switch model.kind {
            case .whisper:
                let probe = WhisperEngine()
                try await probe.load(modelURL: url, vadModelURL: nil)
                await probe.unload()
            case .llm:
                let probe = MLXTextCleaner()
                try await probe.load(modelDirectory: url)
                await probe.unload()
            }
        }
        audio.onLevel = { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        hotkey.onEvent = { [weak self] event in self?.handle(event) }

        guard !Self.isHeadless else { return }
        Analytics.start()
        overlay = OverlayController(coordinator: self)
        startHotkey()
        if settings.preloadModels { loadTask = loadModels() }
    }

    /// Starts the event tap; if Input Monitoring isn't granted yet, it's retried when permissions refresh.
    func startHotkey() {
        hotkey.hotkey = settings.hotkey
        hotkey.start()
    }

    func handle(_ event: HotkeyMonitor.Event) {
        Log.app.info("Hotkey: \(String(describing: event), privacy: .public)")
        switch event {
        case .pressed: beginRecording()
        case .released: endRecording()
        case .cancelled: cancelRecording()
        }
    }

    // MARK: - Session

    private func beginRecording() {
        switch phase {
        case .idle, .done, .message: break
        default: return  // still finishing the previous dictation
        }
        hotkey.hotkey = settings.hotkey  // settings apply from the next recording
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
        unloadTask?.cancel()
        unloadAt = nil
        pressedAt = .now
        phase = .recording
        loadTask = loadModels()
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
        let releasedAt = ContinuousClock.now
        phase = .finalizing
        sessionTask = Task { await finish(samples: samples, heldFor: heldFor, releasedAt: releasedAt) }
    }

    private func finish(samples: [Float], heldFor: Duration, releasedAt: ContinuousClock.Instant) async {
        do {
            try await loadTask?.value
            let raw = TranscriptFilter.clean(try await speech.transcribe(samples), clipWasQuiet: AudioLevel.isQuiet(samples))
            let whisperDone = ContinuousClock.now
            guard !raw.isEmpty else {
                phase = .idle
                return
            }

            var text = raw
            var cleanupMs: Int?
            var fellBack = false
            let rawWords = raw.split(separator: " ").count
            if cleanerLoaded, settings.cleanupEnabled, rawWords >= 4 {
                phase = .cleaning
                let prompt = settings.customCleanupPrompt ?? CleanupPrompt.defaultSystemPrompt
                let output = try? await withTimeout(cleanupTimeout(rawWords)) { [cleaner] in try await cleaner.clean(raw, systemPrompt: prompt) }
                if let output, let valid = CleanupPrompt.validate(output, input: raw) { text = valid } else { fellBack = true }
                cleanupMs = (ContinuousClock.now - whisperDone).milliseconds
            }

            phase = .inserting
            let result = await inserter.insert(text)
            stats.record(SessionRecord(words: text.split(whereSeparator: \.isWhitespace).count,
                                       speechSeconds: heldFor.seconds,
                                       whisperMs: (whisperDone - releasedAt).milliseconds,
                                       cleanupMs: cleanupMs, cleanupFellBack: fellBack))
            trackDictation()
            switch result {
            case .pasted: show(.done)
            case .copiedOnly(let reason): show(.message(reason))
            }
        } catch {
            Log.app.error("Session failed: \(error.localizedDescription, privacy: .public)")
            show(.message(error.localizedDescription))
        }
        scheduleUnload()
    }

    private func trackDictation() {
        let props: [String: any Value] = [
            "speechModel": settings.whisperModelID,
            "cleanupModel": settings.llmModelID ?? "none",
            "cleanupEnabled": settings.cleanupEnabled,
            "liveText": settings.liveText.rawValue,
        ]
        Analytics.track("dictation", props)
        Analytics.trackMonthlyActive(props)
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

    // MARK: - Models

    /// Loads the selected models if needed; the overlay shows "Loading" meanwhile.
    /// Loading a model that's already loaded is a no-op, and a newly selected one replaces the old.
    private func loadModels() -> Task<Void, Error> {
        let whisper = models.model(id: settings.whisperModelID).flatMap { models.isReady($0) ? models.localURL(for: $0) : nil }
        let vad = FileManager.default.fileExists(atPath: models.vadURL.path) ? models.vadURL : nil
        let llm = settings.cleanupEnabled
            ? settings.llmModelID.flatMap(models.model(id:)).flatMap { models.isReady($0) ? models.localURL(for: $0) : nil }
            : nil
        let previous = loadTask
        return Task {
            _ = try? await previous?.value
            isLoadingModels = !speechLoaded
            defer { isLoadingModels = false }
            if let whisper {
                do {
                    try await speech.load(modelURL: whisper, vadModelURL: vad)
                    speechLoaded = true
                    modelLoadError = nil
                } catch {
                    modelLoadError = "Speech model failed to load"
                    throw error
                }
            }
            if let llm {
                do {
                    try await cleaner.load(modelDirectory: llm)
                    cleanerLoaded = true
                } catch {
                    // Cleanup is optional: keep dictating with raw text.
                    Log.cleanup.error("Cleanup model failed to load: \(error.localizedDescription, privacy: .public)")
                    cleanerLoaded = false
                    modelLoadError = "Cleanup model failed to load"
                }
            } else {
                cleanerLoaded = false
            }
        }
    }

    /// Frees model memory after the idle timeout chosen in Settings.
    private func scheduleUnload() {
        unloadTask?.cancel()
        let minutes = settings.unloadAfterMinutes
        unloadAt = nil
        guard minutes > 0 else { return }
        unloadAt = .now.addingTimeInterval(TimeInterval(minutes * 60))
        unloadTask = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            guard !Task.isCancelled, phase == .idle else { return }
            await speech.unload()
            await cleaner.unload()
            speechLoaded = false
            cleanerLoaded = false
            unloadAt = nil
            Log.app.info("Unloaded models after \(minutes) idle minutes")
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

/// Runs `operation`, throwing `CleanupError.timedOut` if it takes longer than `limit`.
nonisolated func withTimeout<T: Sendable>(_ limit: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: limit)
            throw CleanupError.timedOut
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

extension Duration {
    nonisolated var milliseconds: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
    nonisolated var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

/// Tells the coordinator when Sparkle finds (or stops finding) a newer version.
@MainActor
final class UpdateWatcher: NSObject, SPUUpdaterDelegate {
    var onChange: ((String?) -> Void)?
    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { onChange?(version) }  // Sparkle calls delegates on the main thread
    }
    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { onChange?(nil) }
    }
}
