import Foundation
import Testing
@testable import VoiceDebrief

/// When "Email this" shows under a note, and when the app opens on what was shared into it.
@Suite("Finding what I came for")
@MainActor
struct FirstFindTests {
    private var finished: Note {
        Note(id: "n", createdAt: Date(), run: SampleData.finished.run, audioName: nil, processing: false)
    }

    @Test func emailThisShowsOnAFinishedNoteWithNobodyToSendTo() {
        #expect(UnderNote.of(finished, offersSend: true, anyone: false, beingMade: false) == .email)
        #expect(UnderNote.of(finished, offersSend: true, anyone: true, beingMade: false) == .send)
    }

    @Test func emailThisIsNotThereWhileTheNoteIsMadeOrWhereEmailIsNotOffered() {
        #expect(UnderNote.of(finished, offersSend: true, anyone: false, beingMade: true) == .nothing)
        var processing = finished
        processing.processing = true
        #expect(UnderNote.of(processing, offersSend: false, anyone: false, beingMade: false) == .nothing)
        var wordsOnly = finished
        wordsOnly.run.debrief = nil
        #expect(UnderNote.of(wordsOnly, offersSend: true, anyone: false, beingMade: false) == .nothing)
    }

    @Test func oneSharedNoteOpensAndSeveralOpenTheList() {
        #expect(SharedArrival.opens(SharedIn(ids: ["a"]), recording: false, pageOpen: false, covered: false) == .note("a"))
        #expect(SharedArrival.opens(SharedIn(ids: ["a", "b"]), recording: false, pageOpen: false, covered: false) == .notes)
    }

    @Test func nothingIsPulledAwayAndARecordingComesFirst() {
        #expect(SharedArrival.opens(SharedIn(ids: ["a"]), recording: true, pageOpen: false, covered: false) == .stay)
        #expect(SharedArrival.opens(SharedIn(ids: ["a"]), recording: false, pageOpen: true, covered: false) == .stay)
        #expect(SharedArrival.opens(SharedIn(ids: ["a"]), recording: false, pageOpen: false, covered: true) == .stay)
        #expect(SharedArrival.opens(SharedIn(ids: []), recording: false, pageOpen: false, covered: false) == .stay)
    }

    @Test func theClosingWelcomeIsNotInTheWayButARecordingAndAPageAre() {
        let held = SharedIn(ids: ["a"], welcomeClosing: true)
        #expect(SharedArrival.opens(held, recording: false, pageOpen: false, covered: true) == .note("a"))
        #expect(SharedArrival.opens(held, recording: true, pageOpen: false, covered: true) == .stay)
        #expect(SharedArrival.opens(held, recording: false, pageOpen: true, covered: true) == .stay)
    }

    @Test func onlyWhatComesAsTheAppOpensOrIsBehindIsShown() {
        #expect(ShareIntake.isArrival(comingToFront: true, inFront: true))
        #expect(ShareIntake.isArrival(comingToFront: false, inFront: false))
        #expect(!ShareIntake.isArrival(comingToFront: false, inFront: true))
    }

    @Test func whatWaitsUnderTheWelcomeIsHandedOverOnceWhenItCloses() {
        let opener = NoteOpener()
        opener.welcomeUp = true
        opener.bring(["a"])
        opener.bring(["b"])
        #expect(opener.handOver(onRecord: true) == nil)
        opener.welcomeUp = false
        #expect(opener.handOver(onRecord: true) == SharedIn(ids: ["a", "b"], welcomeClosing: true))
        #expect(opener.handOver(onRecord: true) == nil)
    }

    @Test func withoutTheWelcomeOnlyTheNewestArrivalCountsAndOnlyOnRecord() {
        let opener = NoteOpener()
        opener.bring(["a"])
        #expect(opener.handOver(onRecord: false) == nil)
        opener.bring(["b"])
        #expect(opener.handOver(onRecord: true) == SharedIn(ids: ["b"]))
    }

    @Test func theWelcomesButtonSaysWhereItLeads() {
        #expect(WelcomeView.buttonTitle(waiting: 0) == "Go to Record")
        #expect(WelcomeView.buttonTitle(waiting: 1) == "See your note")
        #expect(WelcomeView.buttonTitle(waiting: 2) == "See your notes")
    }

    @Test func aRecordingThatIsStartingCountsAsTheMicrophoneInUse() {
        let session = DebriefSession(store: NoteStore(root: FileManager.default.temporaryDirectory
            .appending(path: "first-find-\(UUID().uuidString)", directoryHint: .isDirectory)))
        #expect(!session.microphoneInUse)
        session.holdSampleStart()
        #expect(session.microphoneInUse)
        session.showSample(phase: .recording(since: Date()), recordingNote: "n")
        #expect(session.microphoneInUse)
    }

    @Test func theShareSheetPromisesADebriefOnlyWhereOneIsWritten() {
        let does = "Not summed up yet. Opening VoiceDebrief does that."
        let words = "Not summed up yet. Opening VoiceDebrief types out the words."
        #expect(ShareTold.onDevice.keptLine(transcriptOnly: false) == does)
        #expect(ShareTold.online.keptLine(transcriptOnly: false) == does)
        #expect(ShareTold.online.keptLine(transcriptOnly: true) == words)
        #expect(ShareTold.cannot.keptLine(transcriptOnly: false) == words)
        #expect(ShareTold.unknown.keptLine(transcriptOnly: false) == words)
    }
}
