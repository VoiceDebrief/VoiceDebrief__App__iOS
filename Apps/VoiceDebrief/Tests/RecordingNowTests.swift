import Foundation
import Testing
@testable import VoiceDebrief

/// A note whose recording is being made is not an interrupted one.
@Suite("A note being recorded now")
@MainActor
struct RecordingNowTests {
    @Test func itsRowSaysRecordingNowAndTheBriefingDoesNotCountIt() throws {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        let (note, _) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        session.showSample(phase: .recording(since: Date()), recordingNote: note.id)
        #expect(session.isRecordingNote(note.id))
        #expect(session.isUnderWay(note.id))

        let kept = try #require(session.store.note(note.id))
        #expect(NoteMark.of(kept, working: nil, recording: true) == .working("Recording now"))
        // Without a recording under way it is what it was.
        #expect(NoteMark.of(kept, working: nil) == .degraded("Interrupted"))
        #expect(InboxView.status(of: kept, answered: false, underWay: true) == "Being written up")

        let since = Date(timeIntervalSince1970: 0)
        let recording = Briefing.make(notes: [kept], since: since, lastVersion: "v1", version: "v1", underWay: [kept.id])
        #expect(!recording.lines.contains { $0.contains("interrupted") })
        let cutOff = Briefing.make(notes: [kept], since: since, lastVersion: "v1", version: "v1")
        #expect(cutOff.lines.contains { $0.contains("interrupted") })
    }
}
