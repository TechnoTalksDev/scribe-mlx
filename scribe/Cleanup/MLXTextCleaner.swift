import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

/// Runs a small local LLM (via MLX) to clean dictated text. One model resident at a time.
actor MLXTextCleaner: TextCleaner {
    private var container: ModelContainer?
    private var loadedDirectory: URL?

    func load(modelDirectory: URL) async throws {
        if modelDirectory == loadedDirectory, container != nil { return }
        let newContainer = try await LLMModelFactory.shared.loadContainer(from: modelDirectory, using: TransformersTokenizerLoader())
        // Swap only after the new one is ready, so the previous model keeps serving until then.
        container = newContainer
        loadedDirectory = modelDirectory
        prefix = nil
        Log.cleanup.info("Loaded \(modelDirectory.lastPathComponent, privacy: .public)")
    }

    func clean(_ text: String, systemPrompt: String) async throws -> String {
        guard let container else { throw CleanupError.notLoaded }
        let prepared = try await container.prepare(input: Self.input(text, systemPrompt: systemPrompt))
        let parameters = GenerateParameters(maxTokens: CleanupPrompt.maxTokens(for: text), temperature: 0)

        // The system prompt and examples are ~600 tokens and the same every time; prefilling them was
        // ~70% of a short cleanup. Reuse their KV cache and prefill only the transcript turn.
        var prefix = self.prefix
        if prefix?.systemPrompt != systemPrompt {
            prefix = try await makePrefix(container, systemPrompt: systemPrompt)
            // A model swapped in during the await must not inherit this model's cache.
            if self.container === container { self.prefix = prefix }
        }
        let tokens = prepared.text.tokens.asArray(Int.self)
        var input = prepared
        var cache: [KVCache]?
        if let prefix, tokens.count > prefix.tokens.count, tokens.starts(with: prefix.tokens) {
            input = LMInput(tokens: MLXArray(Array(tokens[prefix.tokens.count...])))
            cache = prefix.cache.map { $0.copy() }
        }

        let job = Unchecked(value: (input, cache))
        let stream = try await container.perform { context in
            try MLXLMCommon.generate(input: job.value.0, cache: job.value.1, parameters: parameters, context: context)
        }
        var output = ""
        for await event in stream {
            if Task.isCancelled { break }
            if case .chunk(let chunk) = event { output += chunk }
        }
        return output
    }

    func unload() {
        container = nil
        loadedDirectory = nil
        prefix = nil
    }

    nonisolated private static func input(_ text: String, systemPrompt: String) -> UserInput {
        var messages: [Chat.Message] = [.system(systemPrompt)]
        for example in CleanupPrompt.examples {
            messages.append(.user(CleanupPrompt.wrap(example.input)))
            messages.append(.assistant(example.output))
        }
        messages.append(.user(CleanupPrompt.wrap(text)))
        // Qwen3 templates think by default; turn it off or the answer starts with reasoning.
        return UserInput(chat: messages, additionalContext: ["enable_thinking": false])
    }

    /// The prompt tokens every cleanup shares, prefilled into a KV cache. The shared part is found by
    /// comparing two rendered prompts, since templates can render earlier turns differently (Qwen3
    /// adds an empty think block to the last assistant turn only).
    private func makePrefix(_ container: ModelContainer, systemPrompt: String) async throws -> Prefix? {
        let a = try await container.prepare(input: Self.input("Hello.", systemPrompt: systemPrompt)).text.tokens.asArray(Int.self)
        let b = try await container.prepare(input: Self.input("um 42 no wait", systemPrompt: systemPrompt)).text.tokens.asArray(Int.self)
        let tokens = Array(zip(a, b).prefix { $0 == $1 }.map(\.0))
        guard !tokens.isEmpty else { return nil }
        let box = try await container.perform { context in
            let cache = try context.model.newCache(parameters: nil)
            let text = LMInput.Text(tokens: MLXArray(tokens))[text: .newAxis]
            _ = context.model.nextTokenLogits(text, cache: cache, state: nil)
            eval(cache)
            return Unchecked(value: cache)
        }
        return Prefix(systemPrompt: systemPrompt, tokens: tokens, cache: box.value)
    }

    private struct Prefix {
        let systemPrompt: String
        let tokens: [Int]
        let cache: [KVCache]
    }
    private var prefix: Prefix?
}

/// Moves a model input or KV cache across `ModelContainer.perform`. Safe because the sender keeps no other
/// reference: caches crossing it are fresh copies or newly built.
nonisolated private struct Unchecked<T>: @unchecked Sendable {
    let value: T
}

/// Loads swift-transformers tokenizers for MLX. Hand-written instead of the MLXHuggingFace macros,
/// so the project needs no macro trust prompt.
nonisolated struct TransformersTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

nonisolated private struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
