import Foundation
import os
import whisper

/// Owns one whisper.cpp context. Being an actor means only one inference runs at a time.
actor WhisperEngine: SpeechRecognizer {
    private var context: OpaquePointer?
    private var modelURL: URL?
    private var vadModelPath: String?
    private let language = "en"  // English dictation only; also correct for multilingual models

    /// Number of performance cores; whisper.cpp runs best with one thread per P-core.
    private let threadCount: Int32 = {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        return max(cores, 2)
    }()

    var isLoaded: Bool { context != nil }

    func load(modelURL: URL, vadModelURL: URL?) throws {
        vadModelPath = vadModelURL.map(\.path)
        if modelURL == self.modelURL, context != nil { return }
        unload()
        var params = whisper_context_default_params()
        params.use_gpu = true
        params.flash_attn = true
        guard let ctx = whisper_init_from_file_with_params(modelURL.path, params) else {
            throw SpeechError.modelLoadFailed(modelURL.lastPathComponent)
        }
        context = ctx
        self.modelURL = modelURL
        Log.speech.info("Loaded \(modelURL.lastPathComponent, privacy: .public)")
    }

    func transcribe(_ samples: [Float]) throws -> String {
        guard let context else { throw SpeechError.notLoaded }
        // Greedy: beam search (5 beams) measured 0.84-1.5 s vs ~0.8 s for an 11 s clip with identical text.
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = threadCount
        params.no_context = true
        params.no_timestamps = true
        params.single_segment = false
        params.print_progress = false
        params.print_realtime = false
        params.print_special = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.temperature = 0

        let vadPath = vadModelPath
        let result: Int32 = language.withCString { lang in
            params.language = lang
            if let vadPath {
                return vadPath.withCString { vad in
                    params.vad = true
                    params.vad_model_path = vad
                    return whisper_full(context, params, samples, Int32(samples.count))
                }
            }
            return whisper_full(context, params, samples, Int32(samples.count))
        }
        guard result == 0 else { throw SpeechError.inferenceFailed(result) }

        var text = ""
        for i in 0..<whisper_full_n_segments(context) {
            text += String(cString: whisper_full_get_segment_text(context, i))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func unload() {
        if let context { whisper_free(context) }
        context = nil
        modelURL = nil
    }
}
