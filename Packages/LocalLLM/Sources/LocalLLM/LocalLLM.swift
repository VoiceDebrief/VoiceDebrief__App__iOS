import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

/// How one request went, in numbers a person can compare across devices.
public struct LocalLLMStats: Codable, Equatable, Sendable {
    public var promptTokens: Int
    public var generatedTokens: Int
    public var promptSeconds: Double
    public var generateSeconds: Double
    /// The most memory MLX held on the GPU during the request (weights, cache and buffers), in bytes.
    public var peakMemoryBytes: Int

    public init(promptTokens: Int, generatedTokens: Int, promptSeconds: Double, generateSeconds: Double,
                peakMemoryBytes: Int) {
        self.promptTokens = promptTokens
        self.generatedTokens = generatedTokens
        self.promptSeconds = promptSeconds
        self.generateSeconds = generateSeconds
        self.peakMemoryBytes = peakMemoryBytes
    }

    public var promptTokensPerSecond: Double { promptSeconds > 0 ? Double(promptTokens) / promptSeconds : 0 }
    public var tokensPerSecond: Double { generateSeconds > 0 ? Double(generatedTokens) / generateSeconds : 0 }
}

public struct LocalLLMReply: Sendable {
    public var text: String
    public var stats: LocalLLMStats
    /// True when `shouldStop` ended the answer early: `text` is then cut short.
    public var stopped = false
}

public enum LocalLLMError: LocalizedError {
    case notLoaded

    public var errorDescription: String? {
        switch self {
        case .notLoaded: return "The local model is not loaded."
        }
    }
}

/// One model, loaded from a folder on the device, asked one question at a time in a fresh chat
/// (no history carries over between requests, as with Apple's model).
public actor LocalLLM {
    public let directory: URL
    private var container: ModelContainer?

    public init(directory: URL) {
        self.directory = directory
    }

    public var isLoaded: Bool { container != nil }

    /// Reads the weights into memory. Returns the seconds it took, or 0 when it was already loaded.
    @discardableResult
    public func load() async throws -> Double {
        if container != nil { return 0 }
        // A small buffer cache: the iPad's memory is shared with everything else the app does.
        Memory.cacheLimit = 32 * 1024 * 1024
        let started = Date()
        container = try await LLMModelFactory.shared.loadContainer(from: directory, using: TransformersTokenizerLoader())
        return Date().timeIntervalSince(started)
    }

    /// Lets the memory go. The next request loads again.
    public func unload() {
        container = nil
        Memory.clearCache()
    }

    /// The MLX memory in use now, in bytes.
    public static var activeMemoryBytes: Int { Memory.activeMemory }

    /// `shouldStop` is asked before each piece of the answer is taken; true ends generation there (the app
    /// uses it when iOS sends it to the background, where it may not use the GPU).
    public func respond(to prompt: String, maxTokens: Int = 800,
                        shouldStop: @escaping @Sendable () -> Bool = { false }) async throws -> LocalLLMReply {
        guard let container else { throw LocalLLMError.notLoaded }
        Memory.peakMemory = 0  // the setter resets the peak; the value is ignored
        // Qwen3's recommended settings without thinking; thinking is switched off in the chat template,
        // so the whole token budget goes to the answer.
        let parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0.7, topP: 0.8, topK: 20)
        let session = ChatSession(container, generateParameters: parameters,
                                  additionalContext: ["enable_thinking": false])
        var text = ""
        var info: GenerateCompletionInfo?
        var stopped = false
        for try await event in session.streamDetails(to: prompt) {
            if shouldStop() { stopped = true; break }  // leaving the loop ends the stream and its generation
            switch event {
            case .chunk(let piece): text += piece
            case .info(let done): info = done
            default: break
            }
        }
        let stats = LocalLLMStats(promptTokens: info?.promptTokenCount ?? 0,
                                  generatedTokens: info?.generationTokenCount ?? 0,
                                  promptSeconds: info?.promptTime ?? 0,
                                  generateSeconds: info?.generateTime ?? 0,
                                  peakMemoryBytes: Memory.peakMemory)
        Memory.clearCache()
        return LocalLLMReply(text: LocalLLM.withoutThinking(text), stats: stats, stopped: stopped)
    }

    /// Qwen3 can still open an empty `<think></think>` block with thinking switched off; it is not part of the answer.
    public static func withoutThinking(_ text: String) -> String {
        var out = text
        while let open = out.range(of: "<think>") {
            if let close = out.range(of: "</think>", range: open.upperBound..<out.endIndex) {
                out.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                out.removeSubrange(open.lowerBound..<out.endIndex)
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// swift-transformers' tokenizer, in the shape mlx-swift-lm asks for (the same bridge as its
/// MLXHuggingFace macros write, without the macros).
struct TransformersTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await Tokenizers.AutoTokenizer.from(modelFolder: directory)
        return TokenizerBridge(upstream)
    }
}

struct TokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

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
