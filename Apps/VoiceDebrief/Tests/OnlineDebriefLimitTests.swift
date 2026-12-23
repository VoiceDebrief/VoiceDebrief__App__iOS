import Foundation
import Testing
@testable import VoiceDebrief

/// Holds every request against the service's two limits and answers each with a short stub.
private final class LimitedTransport: OnlineTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [(bytes: Int, prompt: String)] = []
    /// The output tokens each answer reports, first to last; 100 after the list ends.
    private var tokens: [Int]
    init(tokens: [Int] = []) { self.tokens = tokens }
    var requests: [(bytes: Int, prompt: String)] { lock.withLock { all } }

    func post(_ body: Data) async throws -> (status: Int, data: Data) {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: String]
        let used = lock.withLock { () -> Int in
            all.append((body.count, object?["prompt"] ?? ""))
            return tokens.isEmpty ? 100 : tokens.removeFirst()
        }
        return (200, Data(#"{"text":"- a short point","outTokens":\#(used)}"#.utf8))
    }
}

/// Invented transcripts, long enough to be read in parts, in text that takes one, two, three and four bytes a
/// character, and with characters JSON has to escape.
@Suite("A long note through the online debrief")
struct OnlineDebriefLimitTests {
    static let scripts = [
        "We agreed that Sam sends the plan on Friday and the price stays as it was. ",
        "Ficou decidido que a Maria envia o orçamento até quinta-feira, não há pressa. ",
        "Συμφωνήσαμε ότι η Μαρία στέλνει το σχέδιο την Παρασκευή. ",
        "金曜日に計画を送ることになりました。値段は変わりません。",
        "Done 👍🏽 see \"the plan\" at a/b\\c 🎉 ",
    ]

    private static func consented(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        OnlineDebriefConsent.accept(defaults)
        return defaults
    }

    private static func lines(_ sentence: String, characters: Int) -> [TranscriptLine] {
        let text = String(repeating: sentence, count: 3)
        return (0..<(characters / text.count + 1)).map { TranscriptLine(startMs: $0 * 8000, endMs: $0 * 8000 + 7000, text: text) }
    }

    private static func expectWithinLimits(_ transport: LimitedTransport) {
        for request in transport.requests {
            #expect(request.prompt.utf16.count <= OnlineDebriefFacts.maxPromptChars)
            #expect(request.bytes <= OnlineDebriefFacts.maxBodyBytes)
        }
    }

    @Test(arguments: OnlineDebriefLimitTests.scripts.indices)
    func everyRequestForALongNoteFits(_ index: Int) async throws {
        let defaults = Self.consented("vd.test.onlineLimits\(index)")
        let transport = LimitedTransport()
        let voice = DebriefPrompt.voice(forLocale: "en-GB")
        // About an hour and a half of speech.
        let lines = Self.lines(Self.scripts[index], characters: 90_000)
        let budget = Chunker.characterBudget(contextSize: OnlineDebriefFacts.contextSize)
        let chunks = Chunker.chunks(lines, budget: budget, byteBudget: OnlineDebriefFacts.partBytes)
        #expect(chunks.count > 1)
        #expect(chunks.flatMap { $0 }.count == lines.count)
        for (part, chunk) in chunks.enumerated() {
            let prompt = DebriefPrompt.notes(section: part + 1, of: chunks.count, transcript: Transcript.timedText(chunk), voice: voice)
            let reply = try await OnlineDebrief.respond(to: prompt, transport: transport, defaults: defaults)
            // Parts are cut by bytes as well, so none of them has to be shortened.
            #expect(reply.shorteningRequests == 0)
        }
        #expect(transport.requests.count == chunks.count)
        // The notes on very many parts, each as long as an answer may be.
        let answer = String(repeating: "- " + Self.scripts[index] + "\n", count: 40)
        let notes = (1...30).map { "Part \($0):\n" + answer }.joined(separator: "\n\n")
        let merge = DebriefPrompt.merge(notes: notes, voice: voice)
        _ = try await OnlineDebrief.respond(to: merge, transport: transport, defaults: defaults)
        Self.expectWithinLimits(transport)
        // The last request is still the merge, with its instructions.
        #expect(transport.requests.last?.prompt.hasPrefix("Below are notes on each part") == true)
    }

    /// A transcript short enough in characters for one request and too big for it in bytes.
    @Test func oneRequestTooBigInBytesIsMadeShorterFirst() async throws {
        let defaults = Self.consented("vd.test.onlineBytes")
        let transport = LimitedTransport()
        let transcript = Transcript.timedText(Self.lines(Self.scripts[3], characters: 30_000))
        let prompt = DebriefPrompt.debrief(transcript: transcript, voice: DebriefPrompt.voice(forLocale: "ja-JP"))
        #expect(prompt.utf16.count < OnlineDebriefFacts.maxPromptChars)
        let reply = try await OnlineDebrief.respond(to: prompt, transport: transport, defaults: defaults)
        #expect(transport.requests.count > 1)
        #expect(reply.shorteningRequests == transport.requests.count - 1)
        #expect(!reply.cutOff)
        Self.expectWithinLimits(transport)
        #expect(transport.requests.last?.prompt.hasPrefix("Summarise my voice note") == true)
    }

    @Test func aFullPartOfPlainTextIsSentAsItIs() async throws {
        let defaults = Self.consented("vd.test.onlinePlain")
        let transport = LimitedTransport()
        let budget = Chunker.characterBudget(contextSize: OnlineDebriefFacts.contextSize)
        // Short phrases after the first hour, where each time takes the most room.
        let phrases = (0..<3000).map { TranscriptLine(startMs: 3_600_000 + $0 * 2000, endMs: 3_601_000 + $0 * 2000, text: "and then we agreed") }
        let chunk = try #require(Chunker.chunks(phrases, budget: budget).first)
        #expect(Chunker.chunks(phrases, budget: budget).count > 1)
        let voice = DebriefPrompt.voice(forLocale: "en-GB")
        for prompt in [DebriefPrompt.debrief(transcript: Transcript.timedText(chunk), voice: voice),
                       DebriefPrompt.notes(section: 1, of: 3, transcript: Transcript.timedText(chunk), voice: voice)] {
            _ = try await OnlineDebrief.respond(to: prompt, transport: transport, defaults: defaults)
            #expect(transport.requests.last?.prompt == prompt)
        }
        #expect(transport.requests.count == 2)
        Self.expectWithinLimits(transport)
    }

    @Test func aShorteningAnswerCutOffIsAskedAgainInHalvesAndSaidIfStillCut() async throws {
        let transcript = Transcript.timedText(Self.lines(Self.scripts[3], characters: 30_000))
        let prompt = DebriefPrompt.debrief(transcript: transcript, voice: DebriefPrompt.voice(forLocale: "ja-JP"))
        let limit = OnlineDebriefFacts.maxAnswerTokens

        // Cut off once: the halves answer in full.
        let once = LimitedTransport(tokens: [limit])
        let healed = try await OnlineDebrief.respond(to: prompt, transport: once, defaults: Self.consented("vd.test.onlineCutOnce"))
        #expect(!healed.cutOff)
        #expect(healed.shorteningRequests == once.requests.count - 1)
        #expect(healed.shorteningRequests >= 3)
        Self.expectWithinLimits(once)

        // Cut off again in a half: kept, and said.
        let twice = LimitedTransport(tokens: [limit, limit])
        let cut = try await OnlineDebrief.respond(to: prompt, transport: twice, defaults: Self.consented("vd.test.onlineCutTwice"))
        #expect(cut.cutOff)
    }

    @Test func aNoteThatMayNoLongerGoStopsBetweenTheShorteningRequests() async throws {
        struct Stop: Error {}
        @MainActor final class Asked { var times = 0 }
        let asked = await Asked()
        let defaults = Self.consented("vd.test.onlineMaySend")
        let transport = LimitedTransport()
        let text = Self.lines(Self.scripts[0], characters: 120_000).map(\.text).joined(separator: "\n")
        let prompt = DebriefPrompt.merge(notes: text, voice: DebriefPrompt.voice(forLocale: "en-GB"))
        await #expect(throws: Stop.self) {
            _ = try await OnlineDebrief.respond(to: prompt, transport: transport, defaults: defaults) { @MainActor in
                asked.times += 1
                // Sent to somebody after the first request.
                if asked.times > 1 { throw Stop() }
            }
        }
        #expect(transport.requests.count == 1)
    }

    @Test func theNotePageSaysTheTextWasShortened() throws {
        let plain = try #require(DebriefAuthor.line(modelTier: DebriefTier.online.rawValue, device: "iPad"))
        let short = try #require(DebriefAuthor.line(modelTier: DebriefTier.online.rawValue, device: "iPad", shortened: true))
        #expect(!plain.contains("shortened"))
        #expect(short.hasPrefix(plain))
        #expect(short.contains("shortened first"))
    }

    @Test func aKeptDebriefStillSaysItsTextWasShortened() throws {
        var earlier = DebriefRun(source: "Recorded here", localeId: "en-GB")
        earlier.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 1000, text: "The first words")])
        earlier.debrief = "## Key points\n- One"
        earlier.modelTier = DebriefTier.online.rawValue
        earlier.onlineShortening = 2
        var new = DebriefRun(source: "Recorded here", localeId: "en-GB")
        new.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 1000, text: "The second words")])
        let kept = try #require(EarlierRun.settle(new: new, earlier: EarlierRun(run: earlier, clean: nil, fixes: nil)))
        #expect(kept.run.onlineShortening == 2)
    }

    @Test func theRunSaysTheTextWasMadeShorter() {
        #expect(OnlineDebrief.requestsText(parts: 1, shortening: 0) == "One request")
        #expect(OnlineDebrief.requestsText(parts: 1, shortening: 2) == "3 requests")
        #expect(OnlineDebrief.requestsText(parts: 4, shortening: 2) == "Read in 4 parts")
        #expect(OnlineDebrief.shorteningText(requests: 0, cut: false).isEmpty)
        #expect(OnlineDebrief.shorteningText(requests: 2, cut: false).contains("first made shorter (2 more requests)"))
        #expect(OnlineDebrief.shorteningText(requests: 1, cut: true).contains("cut off"))

        var run = DebriefRun(source: "Recorded here", localeId: "ja-JP")
        run.debrief = "## Key points\n- x"
        run.modelTier = DebriefTier.online.rawValue
        #expect(!run.markdown.contains("made shorter"))
        run.onlineShortening = 2
        run.onlineShorteningCut = true
        #expect(run.markdown.contains("first made shorter"))
        #expect(run.markdown.contains("cut off by the length limit"))
    }

    @Test func aLineTooLongForOneRequestIsCutNotDropped() throws {
        let line = String(repeating: "値", count: 50_000)
        let pieces = try OnlineDebrief.pieces(of: line, after: OnlineDebrief.shortenInstructions, installId: UUID().uuidString)
        #expect(pieces.count > 1)
        #expect(pieces.joined() == line)
    }
}
