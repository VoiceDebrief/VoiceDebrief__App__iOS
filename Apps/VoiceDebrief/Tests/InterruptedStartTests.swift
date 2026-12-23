import Foundation
import Testing
@testable import VoiceDebrief

/// A call, or another app taking the microphone, while a recording is still starting. No microphone here: the
/// recording is stood in for by the session's sample seam, as in `NoteAttachmentTests`.
@Suite("A recording interrupted while it is starting")
@MainActor
struct InterruptedStartTests {
    /// The built-in lane's key with a vault and token that do not exist, so nothing here can reach a real lane.
    private static func maria() throws -> Recipient {
        var parts = DeveloperLane.builtInLink.split(separator: ".").map(String.init)
        try #require(parts.count == 4)
        parts[1] = "testvault0"
        parts[2] = String(repeating: "0", count: parts[2].count)
        let recipient = Recipient(name: "Maria", link: parts.joined(separator: "."))
        try #require(recipient.lane != nil)
        return recipient
    }

    private static func recording(audio: Bool = true) throws -> (DebriefSession, String) {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        let (note, url) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        if audio { try Data([1, 2, 3, 4]).write(to: url) } else { try? FileManager.default.removeItem(at: url) }
        session.showSample(phase: .recording(since: Date()), recordingNote: note.id)
        session.redirectRecording(to: try maria())
        return (session, note.id)
    }

    @Test func aContactsPartNoteIsKeptAndNotSent() async throws {
        let (session, id) = try Self.recording()
        session.holdSampleStart()
        await session.recordingWasInterrupted()
        #expect(session.recordingNote == id)
        await session.endSampleStart()

        #expect(session.recordingNote == nil)
        #expect(session.store.note(id) != nil)
        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.queuedSends.isEmpty)
        #expect(session.notice?.contains("It has not been sent to Maria") == true)
    }

    @Test func aCallAfterAFinishStillHoldsThePartNoteBack() async throws {
        let (session, id) = try Self.recording()
        session.holdSampleStart()
        #expect(await session.stopRecording() == nil)
        await session.recordingWasInterrupted()
        await session.endSampleStart()

        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.notice?.contains("It has not been sent to Maria") == true)
    }

    @Test func aFinishWhileStartingStillSends() async throws {
        let (session, id) = try Self.recording()
        session.holdSampleStart()
        #expect(await session.stopRecording() == nil)
        await session.endSampleStart()

        #expect(session.store.note(id)?.pendingSend?.name == "Maria")
        #expect(session.notice == nil)
        session.cancelQueuedSend(id)
    }

    @Test func aRecordingForClaudeCutOffWhileStartingIsStillSent() async throws {
        let (session, id) = try Self.recording()
        // Nothing leaves: the send itself is stood in for.
        session.deliver = { _, _, _ in }
        session.redirectRecording(to: Recipient(name: RecipientStore.builtInName, link: DeveloperLane.builtInLink))
        session.holdSampleStart()
        await session.recordingWasInterrupted()
        await session.endSampleStart()

        #expect(session.store.note(id)?.pendingSend?.name == RecipientStore.builtInName)
        #expect(session.notice?.contains("will be sent to \(RecipientStore.builtInName)") == true)
        session.cancelQueuedSend(id)
    }

    @Test func withNothingRecordedNoNoteIsSaidToBeKept() async throws {
        let (session, id) = try Self.recording(audio: false)
        await session.recordingWasInterrupted()

        #expect(session.store.note(id) == nil)
        #expect(session.notice == nil)
        #expect(session.phase == .failed("Nothing was recorded."))
    }
}
