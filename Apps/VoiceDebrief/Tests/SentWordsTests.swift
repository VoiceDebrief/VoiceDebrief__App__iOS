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
        guard let (note, _) = session.store.begin(source: "Recorded here", localeId: "en-GB") else { return (session, "") }
        session.store.update(note.id, run: run, processing: false)
        session.store.setFixes(note.id, ["marc": "Mark"])
        return (session, note.id)
    }

    private static func sentRun(_ session: DebriefSession, _ id: String) throws -> (DebriefRun, String) {
        let note = try #require(session.store.note(id))
        let messages = try session.sendMessages(for: note, audio: Data([1]), audioName: "a.m4a", at: Date())
        let message = try #require(messages.last)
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
}
