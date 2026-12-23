import Foundation
import Testing
@testable import VoiceDebrief

/// Holds every request against the service's two limits and answers each with a short stub.
private final class LimitedTransport: OnlineTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [(bytes: Int, prompt: String)] = []
    var requests: [(bytes: Int, prompt: String)] { lock.withLock { all } }

    func post(_ body: Data) async throws -> (status: Int, data: Data) {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: String]
        lock.withLock { all.append((body.count, object?["prompt"] ?? "")) }
        return (200, Data(#"{"text":"- a short point"}"#.utf8))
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
        let chunks = Chunker.chunks(lines, budget: budget)
        #expect(chunks.count > 1)
        for (part, chunk) in chunks.enumerated() {
            let prompt = DebriefPrompt.notes(section: part + 1, of: chunks.count, transcript: Transcript.timedText(chunk), voice: voice)
            _ = try await OnlineDebrief.respond(to: prompt, transport: transport, defaults: defaults)
        }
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
        _ = try await OnlineDebrief.respond(to: prompt, transport: transport, defaults: defaults)
        #expect(transport.requests.count > 1)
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

    @Test func aLineTooLongForOneRequestIsCutNotDropped() throws {
        let line = String(repeating: "値", count: 50_000)
        let pieces = try OnlineDebrief.pieces(of: line, after: OnlineDebrief.shortenInstructions, installId: UUID().uuidString)
        #expect(pieces.count > 1)
        #expect(pieces.joined() == line)
    }
}
