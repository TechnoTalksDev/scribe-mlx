import Foundation
import Observation
import os

/// While the key is held, re-transcribes the recent audio every tick and publishes partial text.
@MainActor @Observable
final class LiveTranscriber {
    /// Words the last two results agree on (shown in primary color).
    private(set) var stableText = ""
    /// The rest of the newest result, which may still change (shown in secondary color).
    private(set) var unstableText = ""

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var previous = ""

    var text: String { [stableText, unstableText].filter { !$0.isEmpty }.joined(separator: " ") }

    /// - Parameters:
    ///   - interval: time between ticks; a tick is skipped (not queued) if the last inference overran.
    ///   - windowSeconds: only the most recent audio is transcribed live.
    func start(buffer: RingBuffer, recognizer: any SpeechRecognizer, interval: Duration, windowSeconds: Double = 20) {
        stop()
        stableText = ""
        unstableText = ""
        previous = ""
        let window = Int(AudioCapture.sampleRate * windowSeconds)
        task = Task { [weak self] in
            var heardSpeech = false
            let clock = ContinuousClock()
            var next = clock.now + interval
            while !Task.isCancelled {
                try? await clock.sleep(until: next)
                if Task.isCancelled { break }
                let samples = buffer.last(window)
                // Energy gate: don't run Whisper until someone has actually started talking.
                if !heardSpeech {
                    heardSpeech = !AudioLevel.isQuiet(Array(samples.suffix(Int(AudioCapture.sampleRate))))
                }
                if heardSpeech, !samples.isEmpty {
                    if let raw = try? await recognizer.transcribe(samples), !Task.isCancelled {
                        self?.publish(TranscriptFilter.clean(raw, clipWasQuiet: AudioLevel.isQuiet(samples)))
                    }
                }
                // Skip ticks we missed while inferring instead of running them back to back.
                next += interval
                while next < clock.now { next += interval }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func publish(_ result: String) {
        let stable = Self.commonWordPrefix(previous, result)
        stableText = stable.joined(separator: " ")
        unstableText = result.split(separator: " ").dropFirst(stable.count).joined(separator: " ")
        previous = result
    }

    nonisolated static func commonWordPrefix(_ a: String, _ b: String) -> [String] {
        let wa = a.split(separator: " "), wb = b.split(separator: " ")
        var out: [String] = []
        for (x, y) in zip(wa, wb) {
            guard x == y else { break }
            out.append(String(x))
        }
        return out
    }
}

nonisolated enum AudioLevel {
    /// RMS below this (on a 100 ms frame) is treated as silence or room noise.
    static let speechThreshold: Float = 0.01

    /// True when no 100 ms frame of the clip is louder than `speechThreshold`.
    static func isQuiet(_ samples: [Float]) -> Bool {
        let frame = Int(AudioCapture.sampleRate / 10)
        return samples.withUnsafeBufferPointer { all in
            stride(from: 0, to: all.count, by: frame).allSatisfy { start in
                let slice = UnsafeBufferPointer(rebasing: all[start..<min(start + frame, all.count)])
                return AudioCapture.rms(slice) < speechThreshold
            }
        }
    }
}
