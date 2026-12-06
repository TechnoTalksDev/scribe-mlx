import AVFoundation
import os

/// Records the default microphone into a ring buffer as 16 kHz mono Float32, and reports a level for the meter.
/// The engine only runs between `start()` and `stop()`, so the mic indicator is off while idle.
nonisolated final class AudioCapture: @unchecked Sendable {
    static let sampleRate = 16_000.0

    /// Up to 5 minutes of audio (about 19 MB).
    let buffer = RingBuffer(capacity: Int(sampleRate) * 300)
    /// Called on the audio thread about 30 times a second with an RMS level in 0...1.
    var onLevel: (@Sendable (Float) -> Void)?

    private let engine = AVAudioEngine()
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    private var lastLevelTime: UInt64 = 0
    private var configObserver: NSObjectProtocol?

    init() {
        // The default input device changed (headset plugged in, etc.): rebuild the tap if we're recording.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self, self.engine.isRunning || self.wantsRunning else { return }
            Log.audio.info("Audio configuration changed; restarting capture")
            self.stopEngine()
            try? self.startEngine()
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    private var wantsRunning = false

    static var micAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    static func requestMicAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Clears the buffer and starts recording.
    func start() throws {
        buffer.removeAll()
        wantsRunning = true
        try startEngine()
    }

    func stop() {
        wantsRunning = false
        stopEngine()
        onLevel?(0)
    }

    private func startEngine() throws {
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioError.noInputDevice
        }
        let ratio = Self.sampleRate / inputFormat.sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] pcm, _ in
            self?.process(pcm, converter: converter, ratio: ratio)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    private func stopEngine() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }

    private func process(_ pcm: AVAudioPCMBuffer, converter: AVAudioConverter, ratio: Double) {
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
        nonisolated(unsafe) var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return pcm
        }
        guard error == nil, let channel = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let samples = UnsafeBufferPointer(start: channel, count: Int(out.frameLength))
        buffer.append(samples)

        let now = DispatchTime.now().uptimeNanoseconds
        if now - lastLevelTime > 33_000_000 {  // ~30 Hz
            lastLevelTime = now
            onLevel?(min(1, Self.rms(samples) * 8))
        }
    }

    static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    static func rms(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { rms($0) }
    }
}

enum AudioError: LocalizedError {
    case noInputDevice
    var errorDescription: String? { "No microphone available" }
}
