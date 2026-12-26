import Foundation
import Testing
@testable import VoiceDebrief

/// Who the floating Talk button sends to. No microphone: the recording is stood in for by the session's
/// sample seam, as in `NoteAttachmentTests`, and no lane here can be reached.
@Suite("Who the Talk button sends to")
@MainActor
struct TalkReceiverTests {
    private static let claude = Recipient(name: RecipientStore.builtInName, link: DeveloperLane.builtInLink)

    /// The built-in lane's key with a vault and token that do not exist.
    private static func contact(_ name: String, vault: String = "testvault0") throws -> Recipient {
        var parts = DeveloperLane.builtInLink.split(separator: ".").map(String.init)
        try #require(parts.count == 4)
        parts[1] = vault
        parts[2] = String(repeating: "0", count: parts[2].count)
        let recipient = Recipient(name: name, link: parts.joined(separator: "."))
        try #require(recipient.lane != nil)
        return recipient
    }

    private static func recording() throws -> (DebriefSession, String) {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        session.deliver = { _, _, _ in }
        let (note, audio) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        try Data([1, 2, 3, 4]).write(to: audio)
        session.showSample(phase: .recording(since: Date()), recordingNote: note.id)
        return (session, note.id)
    }

    @Test func theChoiceIsRememberedAndNeverBecomesSomeoneElse() throws {
        let maria = try Self.contact("Maria")
        let ana = try Self.contact("Ana", vault: "testvault1")
        let all = [Self.claude, maria, ana]
        #expect(TalkReceiver.resolve(stored: maria.link, offered: all) == maria)
        #expect(TalkReceiver.resolve(stored: "", offered: all) == nil)
        // Removed: just me, not Claude and not another contact.
        #expect(TalkReceiver.resolve(stored: maria.link, offered: [Self.claude, ana]) == nil)
        // Never chosen: Claude where shown, as before; else just me.
        #expect(TalkReceiver.resolve(stored: nil, offered: all) == Self.claude)
        #expect(TalkReceiver.resolve(stored: nil, offered: [maria, ana]) == nil)
        // Claude chosen, then hidden.
        #expect(TalkReceiver.resolve(stored: Self.claude.link, offered: [maria]) == nil)
    }

    @Test func theWordsNameTheReceiver() {
        #expect(TalkWords.title("Maria") == "Talking to Maria")
        #expect(TalkWords.finishButton("Maria") == "Send to Maria")
        #expect(TalkWords.finish("Maria") == "Send to Maria")
        #expect(TalkWords.start("Maria") == "Talk to Maria")
        #expect(TalkWords.finishButton(nil) == "Keep")
        #expect(!TalkWords.title(nil).contains("Claude"))
        #expect(TalkWords.finish(nil) == "Keep this note, not sent to a person")
        #expect(TalkWords.spokenHint(nil) == "Or say \"stop recording\".")
    }

    @Test func changedToNobodyItIsKeptForNobody() async throws {
        let (session, id) = try Self.recording()
        session.redirectRecording(to: try Self.contact("Maria"))
        session.redirectRecording(to: nil)
        _ = await session.stopRecording()
        let note = try #require(session.store.note(id))
        #expect(note.pendingSend == nil)
        #expect(note.heldFor == nil)
        #expect(!note.isForAPerson)
        #expect(session.queuedSends.isEmpty)
    }

    @Test func theFinalReceiverIsTheOneTheNoteIsFor() async throws {
        let (session, id) = try Self.recording()
        session.redirectRecording(to: Self.claude)
        session.redirectRecording(to: try Self.contact("Maria"))
        _ = await session.stopRecording()
        let note = try #require(session.store.note(id))
        #expect(note.pendingSend?.name == "Maria")
        #expect(note.heldFor == "Maria")
        #expect(note.isForAPerson)
        session.cancelQueuedSend(id)
    }

    @Test func aCallAfterTheReceiverChangedFromClaudeDoesNotSend() async throws {
        let (session, id) = try Self.recording()
        session.redirectRecording(to: Self.claude)
        session.redirectRecording(to: try Self.contact("Maria"))
        await session.recordingWasInterrupted()
        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.store.note(id)?.heldFor == "Maria")
        #expect(session.queuedSends.isEmpty)
    }

    @Test func aContactRemovedWhileRecordingIsNobody() async throws {
        let (session, id) = try Self.recording()
        let maria = try Self.contact("Maria")
        session.redirectRecording(to: maria)
        session.dropRecipient(unlessIn: [Self.claude, maria])
        #expect(session.recordingRecipient == maria)
        session.dropRecipient(unlessIn: [Self.claude])
        #expect(session.recordingRecipient == nil)
        _ = await session.stopRecording()
        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.store.note(id)?.heldFor == nil)
    }
}
