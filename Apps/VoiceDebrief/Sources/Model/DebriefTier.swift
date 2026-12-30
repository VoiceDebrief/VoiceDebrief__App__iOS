import Foundation

/// Which model writes a debrief on this device (spike, issue 054). Apple's model when it is there; on a
/// device Apple Intelligence does not support, the online debrief if the person switched it on (the
/// transcript text only goes out), then a small open model run on the device through MLX, once the
/// person has downloaded it; otherwise none, and the transcript stands alone, as before.
enum DebriefTier: String, Codable, Sendable {
    case apple, online, local, none

    var label: String {
        switch self {
        case .apple: return "Apple's on-device model"
        case .online: return "Online: \(OnlineDebriefFacts.modelName) via \(OnlineDebriefFacts.providerName)"
        case .local: return "Local model (\(LocalModelFacts.displayName), MLX)"
        case .none: return "None: transcript only"
        }
    }
}

/// The facts about the online debrief (issue 054, the opt-in text-only tier) that the line beside each button, its Details, the
/// request and the labels all read, so the words a person agreed to can never differ from what is sent.
enum OnlineDebriefFacts {
    /// A Vercel function that holds the key, limits use and calls the model. Not a secret.
    static let endpoint = URL(string: "https://voicedebrief-online-debrief.vercel.app/api/debrief")!
    /// The first receiver: our own service, which holds the key and keeps nothing.
    static let serviceName = "the VoiceDebrief debrief service"
    static let modelName = "Claude Haiku 5.5"
    static let modelMaker = "Anthropic"
    static let providerName = "OpenRouter"
    /// Raised when the receivers or what is sent change: every yes then lapses, and nothing goes until the next
    /// press. Not raised on 30 December 2026, when one line took the question's place: both stayed the same. The number
    /// is in `Shared`, as the share sheet needs it too.
    static let consentVersion = ShareAppRecord.onlineWords
    /// The service's limits (`services/online-debrief/src/limits.mjs`): a prompt's length as JavaScript counts
    /// it (UTF-16 units), instructions included, and the request body's size in bytes.
    static let maxPromptChars = 40_000
    static let maxBodyBytes = 64 * 1024
    /// What the chunker plans for. Haiku has far more; this gives 34,500 characters of transcript a request,
    /// which leaves room for the instructions and the times inside `maxPromptChars`. Text that takes more bytes a
    /// character than that allows for is made shorter before it is sent (`OnlineDebrief.fitted`).
    static let contextSize = 12_800
    /// The most UTF-8 bytes of transcript in one part, which leaves room in `maxBodyBytes` for the instructions.
    static let partBytes = 58_000
    /// The longest answer the service asks for (`LIMIT_ANSWER_TOKENS`). An answer this long was cut off.
    static let maxAnswerTokens = 800
    static let timeoutSeconds: TimeInterval = 45
}

/// The facts about the local model that the rest of the app needs, without importing MLX.
enum LocalModelFacts {
    static let repo = "mlx-community/Qwen3-1.7B-4bit"
    /// The Hugging Face commit every download comes from (28 April 2025), so every device runs the same files.
    /// Moving to a newer commit is a change to this line and the hashes below, made on purpose.
    static let revision = "3b1b1768f8f8cf8351c712464f906e86c2b8269e"
    /// The SHA-256 of the large files at that commit, checked after download. The smaller files are checked
    /// against the Git blob ids the listing gives for the pinned commit.
    static let sha256: [String: String] = [
        "model.safetensors": "0e86d9677e519323849eac1bc272caae88567a481ff188c431f70be543d9995f",
        "tokenizer.json": "aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4",
    ]
    static let displayName = "Qwen3 1.7B, 4-bit"
    static let approximateBytes: Int64 = 1_000_000_000
    /// What the debrief's chunker is told the context is. Qwen3 has far more, but every token of
    /// context costs memory on a 6 GB iPad; 4,096 is what Apple's model has, so the prompts and the
    /// way a long note is read in parts stay exactly as they are.
    static let contextSize = 4096
    /// Below this much free memory the model is not loaded: the weights are about 1 GB and the
    /// cache and buffers need room on top. iOS ends an app that asks for more than it has.
    static let minimumAvailableBytes = 1_500_000_000
    /// With the model already loaded (the later parts of a long note), the room still needed for its cache and
    /// buffers: a 3,500-token part can take about 0.4 GB.
    static let minimumAvailableLoadedBytes = 500_000_000
    /// The longest answer asked for, in tokens. A debrief is a few hundred.
    static let maxAnswerTokens = 800
}

struct DebriefTierChoice: Equatable, Sendable {
    let tier: DebriefTier
    /// The context the chunker should plan for, or nil when there is no model to ask.
    let contextSize: Int?
    /// Why this tier, in words a screen can show.
    let reason: String
}

enum DebriefTierRule {
    /// - Parameters:
    ///   - appleContext: Apple's model's context size when it is available, else nil.
    ///   - appleReason: Apple's status in words, used when it is not available.
    ///   - availableMemory: what iOS says this app may still use, in bytes; nil when not known.
    ///   - onlineReady: the person switched the online debrief on and agreed to the current wording.
    static func choose(appleContext: Int?, appleReason: String, localDownloaded: Bool, localLoaded: Bool,
                       availableMemory: Int?, onlineReady: Bool = false) -> DebriefTierChoice {
        if let appleContext {
            return DebriefTierChoice(tier: .apple, contextSize: appleContext, reason: "Apple's model is available.")
        }
        if onlineReady {
            return DebriefTierChoice(tier: .online, contextSize: OnlineDebriefFacts.contextSize,
                                     reason: appleReason + " Using the online debrief you switched on.")
        }
        guard localDownloaded else {
            return DebriefTierChoice(tier: .none, contextSize: nil,
                                     reason: appleReason + " To try a debrief without it, download the local model under Settings, Diagnostics, with advanced features on.")
        }
        if !localLoaded, let free = availableMemory, free < LocalModelFacts.minimumAvailableBytes {
            return DebriefTierChoice(tier: .none, contextSize: nil,
                                     reason: "Not enough free memory for the local model (\(ByteSize.text(Int64(free))) free, \(ByteSize.text(Int64(LocalModelFacts.minimumAvailableBytes))) needed). Close other apps and run the note again.")
        }
        return DebriefTierChoice(tier: .local, contextSize: LocalModelFacts.contextSize,
                                 reason: appleReason + " Using the local model instead.")
    }
}

/// How the local model did on one request, for the run and the Diagnostics report.
struct LocalRunStats: Codable, Equatable, Sendable {
    var loadSeconds: Double
    var promptTokens: Int
    var generatedTokens: Int
    var promptSeconds: Double
    var generateSeconds: Double
    /// MLX's own peak (weights, cache, buffers on the GPU), in bytes.
    var peakMLXBytes: Int
    /// The whole app's memory footprint just after the request, in bytes, as iOS counts it.
    var footprintBytes: Int?

    var promptTokensPerSecond: Double { promptSeconds > 0 ? Double(promptTokens) / promptSeconds : 0 }
    var tokensPerSecond: Double { generateSeconds > 0 ? Double(generatedTokens) / generateSeconds : 0 }

    /// "312 tok/s in, 21.4 tok/s out" and the like.
    var speedText: String {
        String(format: "%.0f tok/s reading, %.1f tok/s writing", promptTokensPerSecond, tokensPerSecond)
    }

    /// Several requests (a long note read in parts) as one: times and tokens added, the peaks kept.
    static func combine(_ runs: [LocalRunStats]) -> LocalRunStats? {
        guard var total = runs.first else { return nil }
        for run in runs.dropFirst() {
            total.loadSeconds += run.loadSeconds
            total.promptTokens += run.promptTokens
            total.generatedTokens += run.generatedTokens
            total.promptSeconds += run.promptSeconds
            total.generateSeconds += run.generateSeconds
            total.peakMLXBytes = max(total.peakMLXBytes, run.peakMLXBytes)
            total.footprintBytes = [total.footprintBytes, run.footprintBytes].compactMap { $0 }.max()
        }
        return total
    }
}

enum ByteSize {
    static func text(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}

/// Invented notes for the local model's test buttons. Nobody said these: they were typed by hand so
/// that a test run needs no recording, and each says it is invented.
enum LocalModelSamples {
    static let english = """
        [00:00] Right, this is an invented test note for the local model, nobody actually said this.
        [00:06] Quick catch-up after the call with the printer about the leaflets for the summer fair.
        [00:12] They can do two thousand copies for one hundred and eighty pounds if we send the final file by Wednesday.
        [00:21] Sam still has to check the map on the back, the car park entrance is in the wrong place.
        [00:29] I will email the printer tomorrow morning to confirm the price and the paper weight.
        [00:36] We also talked about the raffle. Jo thinks we should drop it this year because selling tickets took three volunteers all afternoon.
        [00:47] I am not sure, it raised about four hundred pounds last time, so let's decide at the meeting on the twelfth.
        [00:56] Oh and the hall wants the deposit paid before the end of the month, that is on me as well.
        """

    static let portuguese = """
        [00:00] Pronto, esta é uma nota de teste inventada para o modelo local, ninguém disse isto a sério.
        [00:06] Acabei agora a reunião com o empreiteiro sobre as obras na cozinha da casa de Loulé.
        [00:13] Ele consegue começar na segunda-feira, dia quinze, e diz que demora cerca de três semanas.
        [00:21] O orçamento ficou em quatro mil e duzentos euros, mas sem os azulejos, que temos de escolher nós.
        [00:30] A Marta fica de ir à loja em Faro no sábado para ver os azulejos e trazer amostras.
        [00:38] Eu tenho de ligar ao condomínio amanhã para avisar do barulho e pedir a chave da garagem.
        [00:46] Falámos também da janela da sala, mas isso fica para depois do verão, não há pressa.
        [00:54] Ah, e tenho de transferir o sinal de mil euros até sexta-feira, senão ele não reserva a data.
        """
}
