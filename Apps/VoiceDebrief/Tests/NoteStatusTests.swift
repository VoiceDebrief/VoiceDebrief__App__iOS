import Foundation
import Testing
@testable import VoiceDebrief

@Suite("One short status for a note")
struct NoteStatusTests {
    static func note(transcript: Bool = true, debrief: Bool = false) -> Note {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        if transcript { run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 1000, text: "Hello there")]) }
        if debrief { run.debrief = "## In one sentence\nHello." }
        return Note(id: "n", createdAt: Date(timeIntervalSince1970: 100), run: run, audioName: "audio.m4a", processing: false)
    }

    @Test func anInboxRowSaysWhatIsReady() {
        #expect(InboxView.status(of: Self.note(debrief: true), answered: false) == "Transcript and debrief ready")
        #expect(InboxView.status(of: Self.note(), answered: false) == "Transcript only")
    }

    @Test func noAnswerYetIsSaidOnlyWhenClaudeIsExpectedToReply() {
        var toClaude = Self.note(debrief: true)
        toClaude.sends = [NoteSend(to: RecipientStore.builtInName, at: Date(timeIntervalSince1970: 200))]
        #expect(InboxView.status(of: toClaude, answered: false) == "Waiting for Claude's reply")
        #expect(InboxView.status(of: toClaude, answered: true) == "Transcript and debrief ready")
        var toMaria = Self.note(debrief: true)
        toMaria.sends = [NoteSend(to: "Maria", at: Date(timeIntervalSince1970: 200))]
        #expect(InboxView.status(of: toMaria, answered: false) == "Transcript and debrief ready")
    }

    @Test func aNoteSaysWhereItIsOnOneLine() {
        var note = Self.note()
        #expect(NoteDetailView.statusLine(note, deviceWord: "iPad") == "Kept on this iPad")
        note.sends = [NoteSend(to: "Maria", at: Date(timeIntervalSince1970: 200))]
        note.saves = [NoteSave(vaultId: "v", vaultName: "Home", at: Date(timeIntervalSince1970: 300))]
        let line = NoteDetailView.statusLine(note, deviceWord: "iPad")
        #expect(line.hasPrefix("Sent to Maria"))
        #expect(line.hasSuffix("Kept on this iPad · Saved to Home"))
    }
}
