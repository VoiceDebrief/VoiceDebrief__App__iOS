import Foundation
import Testing
@testable import VoiceDebrief

/// A note sent in the app carries its transcript as the note shows it. The words and the debrief here are
/// invented and typed by hand.
@Suite("A send carries the corrected words")
@MainActor
struct SentWordsTests {
    private static let lines = [
        TranscriptLine(startMs: 0, endMs: 1200, text: "Ask Prya about the #um lease."),
        TranscriptLine(startMs: 1400, endMs: 2600, text: "Then ring Marc on Friday.")
    ]

    private static func session() -> (DebriefSession, String) {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        session.yourRules = { WordRules(terms: [GlossaryTerm(word: "Priya", heardAs: ["Prya"], changes: ["Prya"])]) }
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.transcript = Transcript(localeId: "en-GB", lines: lines)
        run.debrief = SuggestedReplyTests.debrief
        guard let made = session.store.begin(source: "Recorded here", localeId: "en-GB") else { return (session, "") }
        let (note, audio) = made
        session.store.update(note.id, run: run, processing: false)
        try? Data([1, 2, 3, 4]).write(to: audio)
        session.store.setFixes(note.id, ["marc": "Mark"])
        return (session, note.id)
    }

    private static func sentRun(_ session: DebriefSession, _ id: String) throws -> (DebriefRun, String) {
        let note = try #require(session.store.note(id))
        let messages = try session.sendMessages(for: note, audio: Data([1]), audioName: "a.m4a", at: Date())
        let message = try #require(messages.first { String(decoding: $0.prefix { $0 != 0x0A }, as: UTF8.self).contains("run.json") })
        let newline = try #require(message.firstIndex(of: 0x0A))
        let body = Data(message[message.index(after: newline)...])
        return (try JSONDecoder().decode(DebriefRun.self, from: body), String(decoding: body, as: UTF8.self))
    }

    @Test func yourWordsAndTheNotesOwnFixesGoWithTheTimesUnchanged() throws {
        let (session, id) = Self.session()
        let (sent, raw) = try Self.sentRun(session, id)
        let lines = try #require(sent.transcript?.lines)
        #expect(lines.map(\.text) == ["Ask Priya about the lease.", "Then ring Mark on Friday."])
        #expect(lines.map(\.startMs) == [0, 1400] && lines.map(\.endMs) == [1200, 2600])
        #expect(sent.transcript?.localeId == "en-GB")
        #expect(!raw.contains("Prya") && !raw.contains("Suggested reply") && !raw.contains("check the address"))
        // The note keeps what was heard.
        #expect(session.store.note(id)?.run.transcript?.lines == Self.lines)
    }

    @Test func aWordKeptAsHeardOnTheNoteGoesAsHeard() throws {
        let (session, id) = Self.session()
        session.store.setKeptAsHeard(id, [WordRules.key("Prya")])
        let (sent, _) = try Self.sentRun(session, id)
        #expect(sent.transcript?.lines.first?.text == "Ask Prya about the lease.")
    }

    @Test func aCleanTextWrittenBeforeTheFixGoesCorrectedAndNoMessageHoldsTheMisheardWord() throws {
        let (session, id) = Self.session()
        var passage = try #require(Passages.split(Self.lines).first)
        passage.clean = "Ask Prya about the lease, then ring Marc on Friday."
        passage.questions = [CleanQuestion(phrase: "Prya about the", question: "Who is Prya?", answer: nil)]
        let stored = CleanText(passages: [passage], madeAt: Date(timeIntervalSince1970: 0),
                               glossaryWords: ["Zebedee"], contextSize: 4096, finished: true)
        session.store.setClean(id, stored)
        let note = try #require(session.store.note(id))
        let messages = try session.sendMessages(for: note, audio: Data([1]), audioName: "a.m4a", at: Date())
        for message in messages {
            let text = String(decoding: message, as: UTF8.self)
            #expect(!text.contains("Prya") && !text.contains("Marc ") && !text.contains("Zebedee"))
        }
        let sent = try #require(note.cleanAsSent(session.yourRules())?.passages.first)
        let run = try Self.sentRun(session, id).0
        #expect(sent.heard == run.transcript?.lines.map(\.text).joined(separator: " "))
        #expect(sent.startMs == 0 && sent.endMs == 2600)
        #expect(sent.clean == "Ask Priya about the lease, then ring Mark on Friday.")
        #expect(sent.questions.first?.phrase == "Priya about the")
        #expect(session.store.note(id)?.clean?.passages == [passage])
        #expect(session.store.note(id)?.clean?.glossaryWords == ["Zebedee"])
    }

    @Test func aFixThatAddsAWordIsNotPutInTwice() {
        let rules = WordRules.none.forNote(fixes: ["Priya": "Priya Shah"])
        #expect(rules.apply("Priya said yes.").text == "Priya Shah said yes.")
        #expect(rules.apply("Priya Shah said yes to Priya's plan.").text == "Priya Shah said yes to Priya Shah's plan.")
    }

    /// Stands in for the lane: keeps what each try carried, and the first try fails.
    @MainActor private final class Tries {
        var all: [[Data]] = []
    }

    @Test func aWordPutRightWhileASendWaitsGoesWithTheNextTry() async throws {
        let (session, id) = Self.session()
        try #require(session.store.audioURL(for: id) != nil)
        // The session's own look for sends left from last time runs first.
        try await Task.sleep(for: .milliseconds(100))
        let tries = Tries()
        session.deliver = { _, messages, _ in
            let count = await MainActor.run { () -> Int in
                tries.all.append(messages)
                return tries.all.count
            }
            if count == 1 { throw URLError(.notConnectedToInternet) }
        }
        // The built-in lane's key with a vault and token that do not exist.
        var parts = DeveloperLane.builtInLink.split(separator: ".").map(String.init)
        try #require(parts.count == 4)
        parts[1] = "testvault0"
        parts[2] = String(repeating: "0", count: parts[2].count)

        session.send(noteId: id, to: Recipient(name: "Maria", link: parts.joined(separator: ".")))
        var waiting = false
        for _ in 0..<500 where !waiting {
            if case .retrying = session.sharing(for: id) { waiting = true }
            else { try await Task.sleep(for: .milliseconds(10)) }
        }
        try #require(waiting)
        session.store.setFixes(id, ["marc": "Mark", "friday": "Monday"])
        session.tryAgainNow(id)
        for _ in 0..<500 where session.store.note(id)?.sends == nil { try await Task.sleep(for: .milliseconds(10)) }

        try #require(tries.all.count == 2)
        let first = tries.all[0].map { String(decoding: $0, as: UTF8.self) }.joined()
        let second = tries.all[1].map { String(decoding: $0, as: UTF8.self) }.joined()
        #expect(first.contains("ring Mark on Friday.") && second.contains("ring Mark on Monday."))
    }
}
