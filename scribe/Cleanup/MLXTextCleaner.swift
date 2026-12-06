import Foundation
import MLXLLM
import MLXLMCommon
import Tokenizers

/// Runs a small local LLM (via MLX) to clean dictated text. One model resident at a time.
actor MLXTextCleaner: TextCleaner {
    private var container: ModelContainer?
    private var loadedDirectory: URL?

    var isLoaded: Bool { container != nil }

    func load(modelDirectory: URL) async throws {
        if modelDirectory == loadedDirectory, container != nil { return }
        let newContainer = try await LLMModelFactory.shared.loadContainer(from: modelDirectory, using: TransformersTokenizerLoader())
        // Swap only after the new one is ready, so the previous model keeps serving until then.
        container = newContainer
        loadedDirectory = modelDirectory
        Log.cleanup.info("Loaded \(modelDirectory.lastPathComponent, privacy: .public)")
    }

    func clean(_ text: String, systemPrompt: String) async throws -> String {
        guard let container else { throw CleanupError.notLoaded }
        var messages: [Chat.Message] = [.system(systemPrompt)]
        for example in CleanupPrompt.examples {
            messages.append(.user(CleanupPrompt.wrap(example.input)))
            messages.append(.assistant(example.output))
        }
        messages.append(.user(CleanupPrompt.wrap(text)))

        // Qwen3 templates think by default; turn it off or the answer starts with reasoning.
        let input = UserInput(chat: messages, additionalContext: ["enable_thinking": false])
        let prepared = try await container.prepare(input: input)
        let parameters = GenerateParameters(maxTokens: CleanupPrompt.maxTokens(for: text), temperature: 0)

        var output = ""
        for await event in try await container.generate(input: prepared, parameters: parameters) {
            if Task.isCancelled { break }
            if case .chunk(let chunk) = event { output += chunk }
        }
        return output
    }

    func unload() {
        container = nil
        loadedDirectory = nil
    }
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
