import AVFoundation
import Foundation
import Testing
@testable import scribe

private final class BundleToken {}

/// Loads a 16 kHz mono WAV fixture as Float32 samples.
func loadFixture(_ name: String) throws -> [Float] {
    let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "wav"))
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

/// Word error rate: word-level edit distance divided by reference length, ignoring case and punctuation.
func wordErrorRate(_ hypothesis: String, reference: String) -> Double {
    func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(["'"]).inverted).filter { !$0.isEmpty }
    }
    let h = words(hypothesis), r = words(reference)
    var row = Array(0...h.count)
    for i in 1...max(r.count, 1) where !r.isEmpty {
        var prev = row[0]; row[0] = i
        for j in stride(from: 1, through: h.count, by: 1) {
            let cur = row[j]
            row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (r[i - 1] == h[j - 1] ? 0 : 1))
            prev = cur
        }
    }
    return r.isEmpty ? Double(h.count) : Double(row[h.count]) / Double(r.count)
}

nonisolated let whisperDir = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Scribe/Models/whisper")
nonisolated let smallEn = whisperDir.appending(path: "ggml-small.en.bin")
nonisolated let vadModel = whisperDir.appending(path: "ggml-silero-v6.2.0.bin")

@Test func werSelfCheck() {
    #expect(wordErrorRate("hello world", reference: "Hello, world!") == 0)
    #expect(wordErrorRate("hello there world", reference: "hello world") == 0.5)
}

@Test func filterDropsHallucinationsOnlyWhenQuiet() {
    #expect(TranscriptFilter.clean(" [BLANK_AUDIO] ", clipWasQuiet: false) == "")
    #expect(TranscriptFilter.clean("Thank you.", clipWasQuiet: true) == "")
    #expect(TranscriptFilter.clean("Thank you.", clipWasQuiet: false) == "Thank you.")
    #expect(TranscriptFilter.clean("(music) Hello  there", clipWasQuiet: false) == "Hello there")
}

@Suite(.serialized, .enabled(if: FileManager.default.fileExists(atPath: smallEn.path), "needs ggml-small.en.bin"))
struct WhisperRegressionTests {
    static let engine = WhisperEngine()

    @Test(arguments: [
        ("jfk", "And so my fellow Americans, ask not what your country can do for you, ask what you can do for your country.", 0.05),
        ("selfcorrect", "Let's meet at three, no wait, four o'clock tomorrow in the main conference room.", 0.15),
        ("long25s", "The quarterly report is almost finished. I still need to add the revenue numbers from the sales team and the updated forecast from finance. After that, I will send a draft to Maria for review, and then we can schedule a meeting with the leadership group early next week to walk through the key findings and decide on the next steps for the product launch. Please make sure the slides are ready by Friday afternoon.", 0.10),
    ])
    func transcribesFixture(name: String, reference: String, maxWER: Double) async throws {
        try await Self.engine.load(modelURL: smallEn, vadModelURL: vadModel)
        let samples = try loadFixture(name)
        _ = try await Self.engine.transcribe(Array(samples.prefix(16_000)))  // warm-up
        let start = ContinuousClock.now
        let text = try await Self.engine.transcribe(samples)
        let elapsed = ContinuousClock.now - start
        let wer = wordErrorRate(text, reference: reference)
        print("[whisper] \(name): \(String(format: "%.1f", Double(samples.count) / 16_000)) s audio in \(elapsed.formatted(.units(allowed: [.milliseconds]))), WER \(String(format: "%.3f", wer)): \(text)")
        #expect(wer <= maxWER)
    }

    @Test func silenceProducesNoText() async throws {
        try await Self.engine.load(modelURL: smallEn, vadModelURL: vadModel)
        let text = try await Self.engine.transcribe([Float](repeating: 0, count: 16_000 * 3))
        #expect(TranscriptFilter.clean(text, clipWasQuiet: true).isEmpty)
    }
}
