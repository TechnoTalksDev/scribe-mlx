import AppKit
import Foundation
import Testing
@testable import scribe

nonisolated final class FakeRecognizer: SpeechRecognizer, @unchecked Sendable {
    var result: Result<String, Error> = .success("um so this is a test of the dictation")
    func load(modelURL: URL, vadModelURL: URL?) async throws {}
    func transcribe(_ samples: [Float]) async throws -> String { try result.get() }
    func unload() async {}
}

nonisolated final class FakeCleaner: TextCleaner, @unchecked Sendable {
    var output = "This is a test of the dictation."
    var delay: Duration = .zero
    func load(modelDirectory: URL) async throws {}
    func clean(_ text: String, systemPrompt: String) async throws -> String {
        try await Task.sleep(for: delay)
        return output
    }
    func unload() async {}
}

final class FakeInserter: TextInserting {
    var inserted: [String] = []
    func insert(_ text: String) async -> InsertResult { inserted.append(text); return .pasted }
}

final class FakeAudio: AudioSource {
    let buffer = RingBuffer(capacity: 16_000 * 10)
    var onLevel: (@Sendable (Float) -> Void)?
    func start() throws { buffer.append([Float](repeating: 0.2, count: 16_000)) }
    func stop() {}
}

@MainActor @Suite(.serialized)
struct AppCoordinatorTests {
    let recognizer = FakeRecognizer()
    let cleaner = FakeCleaner()
    let inserter = FakeInserter()
    let app: AppCoordinator

    init() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "scribe-coord-\(UUID().uuidString)")
        let catalog = try ModelCatalog.decode(Data("""
            { "whisper": [ { "id": "tiny.en", "name": "Tiny", "approxMB": 1, "note": "" } ],
              "llm": [ { "id": "org/model", "name": "M", "approxMB": 1, "note": "" } ],
              "vadFile": "vad.bin", "defaultWhisper": "tiny.en", "defaultLLM": "org/model" }
            """.utf8))
        let models = ModelStore(catalog: catalog, baseDir: dir)
        try FileManager.default.createDirectory(at: models.llmDir.appending(path: "org--model"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: models.whisperDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: models.whisperDir.appending(path: "ggml-tiny.en.bin").path, contents: Data())
        FileManager.default.createFile(atPath: models.llmDir.appending(path: "org--model/.complete").path, contents: Data())
        models.refresh()

        let settings = SettingsStore(defaults: UserDefaults(suiteName: "scribe-tests-\(UUID().uuidString)")!, catalog: catalog)
        settings.liveText = .never
        app = AppCoordinator(settings: settings, models: models, stats: StatsStore(fileURL: dir.appending(path: "stats.json")),
                             speech: recognizer, cleaner: cleaner, inserter: inserter, audio: FakeAudio())
    }

    func dictate(holdFor hold: Duration = .milliseconds(350)) async {
        app.handle(.pressed)
        try? await Task.sleep(for: hold)
        app.handle(.released)
        await app.sessionTask?.value
    }

    @Test func shortTapDoesNothing() async {
        await dictate(holdFor: .milliseconds(50))
        #expect(app.phase == .idle)
        #expect(inserter.inserted.isEmpty)
    }

    @Test func cancelDiscards() async {
        app.handle(.pressed)
        app.handle(.cancelled)
        #expect(app.phase == .idle)
        #expect(inserter.inserted.isEmpty)
    }

    @Test func insertsCleanedTextAndCountsStats() async {
        await dictate()
        #expect(inserter.inserted == ["This is a test of the dictation."])
        #expect(app.phase == .done)
        #expect(app.stats.today().sessions == 1)
        #expect(app.stats.today().words == 7)
    }

    @Test func cleanupTimeoutFallsBackToRawText() async {
        cleaner.delay = .seconds(5)
        app.cleanupTimeout = { _ in .milliseconds(100) }
        await dictate()
        #expect(inserter.inserted == ["um so this is a test of the dictation"])
        #expect(app.stats.today().cleanupFallbacks == 1)
    }

    @Test func invalidCleanupOutputFallsBack() async {
        cleaner.output = "I'm sorry, but I can't help with that request today."
        await dictate()
        #expect(inserter.inserted == ["um so this is a test of the dictation"])
    }

    @Test func recognizerErrorShowsMessage() async {
        recognizer.result = .failure(SpeechError.inferenceFailed(-1))
        await dictate()
        guard case .message = app.phase else { Issue.record("expected an error message, got \(app.phase)"); return }
        #expect(inserter.inserted.isEmpty)
    }
}

@MainActor
struct TextInserterTests {
    @Test func restoresClipboardOnlyIfUnchanged() async {
        let board = NSPasteboard(name: .init("scribe-test-\(UUID().uuidString)"))
        board.clearContents()
        board.setString("original", forType: .string)

        var pasted = false
        let inserter = TextInserter(pasteboard: board, canPostEvents: { true }, isSecureInput: { false }, postPaste: { pasted = true })
        #expect(await inserter.insert("dictated") == .pasted)
        #expect(pasted)
        #expect(board.string(forType: .string) == "original")

        // Something else copies while we wait: leave the user's new clipboard alone.
        let racing = TextInserter(pasteboard: board, canPostEvents: { true }, isSecureInput: { false },
                                  postPaste: { board.clearContents(); board.setString("user copy", forType: .string) })
        _ = await racing.insert("dictated")
        #expect(board.string(forType: .string) == "user copy")
    }

    @Test func withoutAccessibilityLeavesTextCopied() async {
        let board = NSPasteboard(name: .init("scribe-test-\(UUID().uuidString)"))
        let inserter = TextInserter(pasteboard: board, canPostEvents: { false }, isSecureInput: { false }, postPaste: {})
        guard case .copiedOnly = await inserter.insert("hello") else { Issue.record("expected copy-only"); return }
        #expect(board.string(forType: .string) == "hello")
    }
}

struct CleanupValidationTests {
    let input = "um so I was thinking we could meet at four tomorrow"

    @Test func validation() {
        #expect(CleanupPrompt.validate("I was thinking we could meet at four tomorrow.", input: input) != nil)
        #expect(CleanupPrompt.validate("  ", input: input) == nil)
        #expect(CleanupPrompt.validate(String(repeating: "word ", count: 30), input: input) == nil)  // too long
        #expect(CleanupPrompt.validate("Four.", input: input) == nil)  // too short
        #expect(CleanupPrompt.validate("I'm sorry, I can't help with meeting at four.", input: input) == nil)
        #expect(CleanupPrompt.validate("<think>hmm</think>We could meet at four tomorrow.", input: input) == "We could meet at four tomorrow.")
    }
}

@MainActor
struct StatsStoreTests {
    @Test func aggregatesAndRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "stats-\(UUID().uuidString).json")
        let stats = StatsStore(fileURL: url)
        let now = Date()
        let lastWeek = Calendar.current.date(byAdding: .day, value: -8, to: now)!
        stats.record(SessionRecord(words: 10, speechSeconds: 4, whisperMs: 300, cleanupMs: 800, cleanupFellBack: false), on: now)
        stats.record(SessionRecord(words: 5, speechSeconds: 2, whisperMs: 200, cleanupMs: nil, cleanupFellBack: false), on: now)
        stats.record(SessionRecord(words: 7, speechSeconds: 3, whisperMs: 250, cleanupMs: 900, cleanupFellBack: true), on: lastWeek)

        #expect(stats.today(now).words == 15)
        #expect(stats.today(now).sessions == 2)
        #expect(stats.thisWeek(now).words >= 15 && stats.thisWeek(now).words < 22)
        #expect(stats.total().words == 22)
        #expect(stats.total().cleanupFallbacks == 1)
        #expect(stats.lastSevenDays(now).last?.words == 15)

        stats.flush()
        #expect(StatsStore(fileURL: url).total() == stats.total())
        stats.reset()
        #expect(stats.total().sessions == 0)
    }
}
