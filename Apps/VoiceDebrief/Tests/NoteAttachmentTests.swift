import Foundation
import Testing
import UIKit
@testable import VoiceDebrief

/// A picture or typed line goes only with the note it was added to. No microphone here: the recording is
/// stood in for by the session's sample seam, and its audio is four bytes that no model can read, so
/// nothing reaches the send itself.
@Suite("A picture stays with its note")
@MainActor
struct NoteAttachmentTests {
    /// The built-in lane's key with a vault and token that do not exist, so nothing here can reach a real lane.
    private static func contact(_ name: String) throws -> Recipient {
        var parts = DeveloperLane.builtInLink.split(separator: ".").map(String.init)
        try #require(parts.count == 4)
        parts[1] = "testvault0"
        parts[2] = String(repeating: "0", count: parts[2].count)
        let recipient = Recipient(name: name, link: parts.joined(separator: "."))
        try #require(recipient.lane != nil)
        return recipient
    }

    private static func picture() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private static func record(_ session: DebriefSession) throws -> String {
        let (note, audio) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        try Data([1, 2, 3, 4]).write(to: audio)
        session.showSample(phase: .recording(since: Date()), recordingNote: note.id)
        return note.id
    }

    private static func kinds(_ messages: [Data]) throws -> [String] {
        try messages.map { message in
            let header = Data(message.prefix { $0 != 0x0A })
            let json = try #require(try JSONSerialization.jsonObject(with: header) as? [String: Any])
            return try #require(json["kind"] as? String)
        }
    }

    private static func messages(_ session: DebriefSession, _ id: String) throws -> [String] {
        let note = try #require(session.store.note(id))
        return try kinds(session.sendMessages(for: note, audio: Data([1]), audioName: "audio.wav", at: Date()))
    }

    private static func session() -> DebriefSession {
        DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
    }

    @Test func finishingToSomeoneElseSendsThemOnceToThatPersonAndClears() async throws {
        let session = Self.session()
        let id = try Self.record(session)
        session.redirectRecording(to: try Self.contact("Ana"))
        session.attach(picture: Self.picture())
        session.attach(line: "  the sign by the door ")
        session.redirectRecording(to: try Self.contact("Maria"))

        #expect(await session.stopRecording() == id)

        #expect(session.queuedSends == [id: "Maria"])
        #expect(session.store.note(id)?.pendingSend?.name == "Maria")
        #expect(session.attachment.isEmpty)
        #expect(session.store.line(for: id) == "the sign by the door")
        let sent = try Self.messages(session, id)
        #expect(sent.filter { $0 == DeveloperLane.Header.imageKind }.count == 1)
        #expect(sent.filter { $0 == DeveloperLane.Header.textKind }.count == 1)
        session.cancelQueuedSend(id)
    }

    @Test func justMeKeepsBothOnTheNoteAndSendsNothing() async throws {
        let session = Self.session()
        let id = try Self.record(session)
        session.attach(picture: Self.picture())
        session.attach(line: "for me")

        _ = await session.stopRecording()

        #expect(session.store.pictureURL(for: id) != nil)
        #expect(session.store.line(for: id) == "for me")
        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.queuedSends.isEmpty)
        // Still there after the app is opened again.
        #expect(NoteStore(root: session.store.root).line(for: id) == "for me")
    }

    @Test func doNotSendCancelsThePictureWithItsNoteAndKeepsBoth() async throws {
        let session = Self.session()
        let id = try Self.record(session)
        session.redirectRecording(to: try Self.contact("Maria"))
        session.attach(picture: Self.picture())
        _ = await session.stopRecording()

        session.cancelQueuedSend(id)

        #expect(session.store.note(id)?.pendingSend == nil)
        #expect(session.queuedSends.isEmpty)
        #expect(session.store.pictureURL(for: id) != nil)
        // After a relaunch there is no send left that could carry the picture.
        #expect(NoteStore(root: session.store.root).note(id)?.pendingSend == nil)
    }

    @Test func aSendCalledOffBeforeItStartsDoesNotStart() async throws {
        let session = Self.session()
        let (note, audio) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        try Data([1, 2, 3, 4]).write(to: audio)
        session.store.update(note.id, run: note.run, processing: false)
        session.deliver = { _, _, _ in }

        session.send(noteId: note.id, to: try Self.contact("Maria"))
        session.cancelQueuedSend(note.id)
        try await Task.sleep(for: .milliseconds(300))

        #expect(session.sharing(for: note.id) == .idle)
        #expect(session.store.note(note.id)?.sends == nil)
        #expect(session.store.note(note.id)?.sendProblem == nil)
    }

    @Test func nothingCarriesOverToTheNextNote() async throws {
        let session = Self.session()
        let first = try Self.record(session)
        session.attach(picture: Self.picture())
        session.attach(line: "first only")
        // A call, a headphone button or another window: the session stops it, with no screen involved.
        _ = await session.stopRecording(sending: false)
        // A field or a photo picker that answers late.
        session.attach(line: "too late")
        session.attach(picture: Self.picture())
        #expect(session.notice == "The recording had already ended, so the picture was not added.")

        let second = try Self.record(session)
        _ = await session.stopRecording()

        #expect(session.store.line(for: first) == "first only")
        #expect(session.store.line(for: second) == nil)
        #expect(session.store.pictureURL(for: second) == nil)
        let sent = try Self.messages(session, second)
        #expect(!sent.contains(DeveloperLane.Header.imageKind))
        #expect(!sent.contains(DeveloperLane.Header.textKind))
    }

    @Test func aSlowPhotoIsRefusedForAnyOtherRecording() async throws {
        let session = Self.session()
        let first = try Self.record(session)
        _ = await session.stopRecording()
        let second = try Self.record(session)

        session.attach(picked: Self.picture(), to: first)
        #expect(session.attachment.picture == nil)
        #expect(session.notice == "That picture was chosen for a recording that has ended, so it was not added.")

        session.attach(picked: Self.picture(), to: second)
        #expect(session.attachment.picture != nil)
    }

    private static func finishedNote(_ session: DebriefSession) throws -> String {
        let (note, audio) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        try Data([1, 2, 3, 4]).write(to: audio)
        session.store.update(note.id, run: note.run, processing: false)
        return note.id
    }

    /// Stands in for the lane: counts sends and holds each until let go.
    @MainActor private final class Gate {
        var started = 0
        var open = false
    }

    @Test func aSendWaitingBehindAnotherIsCancelled() async throws {
        let session = Self.session()
        // The session's own look for sends left from last time runs first, over an empty library.
        try await Task.sleep(for: .milliseconds(100))
        let gate = Gate()
        session.deliver = { _, _, _ in
            await MainActor.run { gate.started += 1 }
            while await !gate.open { try await Task.sleep(for: .milliseconds(10)) }
        }
        let first = try Self.finishedNote(session)
        let second = try Self.finishedNote(session)
        let maria = try Self.contact("Maria")

        session.send(noteId: first, to: maria)
        for _ in 0..<500 where gate.started == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(gate.started == 1)
        session.send(noteId: second, to: maria)
        for _ in 0..<500 where !session.waitingSends.contains(second) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(session.waitingSends.contains(second))
        session.cancelQueuedSend(second)
        #expect(!session.waitingSends.contains(second))
        gate.open = true
        for _ in 0..<500 where session.store.note(first)?.sends == nil { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))

        #expect(gate.started == 1)
        #expect(session.store.note(first)?.sends?.count == 1)
        #expect(session.store.note(second)?.sends == nil)
    }

    @Test func aPictureLostToAKilledAppHoldsTheSendAndKeepsWhoItWasFor() async throws {
        let before = Self.session()
        let id = try Self.finishedNote(before)
        // As left by a kill between writing down the send and writing the picture.
        before.store.expectAttachment(id)
        before.store.setPendingSend(id, try Self.contact("Maria"))

        let session = DebriefSession(store: NoteStore(root: before.store.root))
        let gate = Gate()
        session.deliver = { _, _, _ in await MainActor.run { gate.started += 1 } }
        for _ in 0..<500 where session.store.note(id)?.sendProblem == nil { try await Task.sleep(for: .milliseconds(10)) }

        #expect(gate.started == 0)
        #expect(session.store.note(id)?.pendingSend?.name == "Maria")
        #expect(session.store.note(id)?.sendProblem == DebriefSession.missingAttachment)
    }

    @Test func aHoldIsKnownFromTheMarkerOrFromTheProblemOnTheNote() throws {
        let session = Self.session()
        let id = try Self.finishedNote(session)
        let maria = try Self.contact("Maria")
        #expect(!session.isHeld(id))
        session.store.expectAttachment(id)
        #expect(session.isHeld(id))
        session.store.stopExpectingAttachment(id)
        // A full disk can refuse the marker: the written problem holds it alone.
        session.store.setPendingSend(id, maria, problem: DebriefSession.missingAttachment)
        #expect(session.isHeld(id))
        // An ordinary failed send is not a hold: it goes again by itself.
        session.store.setPendingSend(id, maria, problem: "no connection")
        #expect(!session.isHeld(id))
    }

    @Test func theSendQuestionNamesWhatTheNoteHolds() throws {
        let session = Self.session()
        let id = try Self.finishedNote(session)
        #expect(session.sendContents(id) == "audio")
        session.store.keepPicture(Data([0xFF, 0xD8]), for: id)
        session.store.keepLine("x", for: id)
        #expect(session.sendContents(id) == "audio, picture and typed line")
        #expect(SendContents.extras(picture: true, line: false) == ", with the picture")
        #expect(SendContents.extras(picture: false, line: false) == "")
    }

    @Test func removingThemFromTheNoteStopsThemGoing() throws {
        let session = Self.session()
        let (note, _) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        session.store.keepPicture(Data([0xFF, 0xD8]), for: note.id)
        session.store.keepLine("x", for: note.id)
        session.store.removeAttachment(note.id)
        let sent = try Self.messages(session, note.id)
        #expect(!sent.contains(DeveloperLane.Header.imageKind))
        #expect(!sent.contains(DeveloperLane.Header.textKind))
    }
}
