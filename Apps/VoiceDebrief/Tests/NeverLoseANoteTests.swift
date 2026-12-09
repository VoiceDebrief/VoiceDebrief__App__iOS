import AVFoundation
import Foundation
import Testing
@testable import VoiceDebrief

/// The guards that keep a voice note from being lost or sent to the wrong place (audit M1 to M5, L1).
@Suite("Never lose a note")
@MainActor
struct NeverLoseANoteTests {
    // MARK: M1, delete

    @Test func aNoteBeingRecordedOrWaitingCannotBeDeleted() throws {
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let session = DebriefSession(store: store)
        let recording = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        let waiting = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        let other = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        session.showSample(phase: .recording(since: Date()), waiting: [waiting.id], recordingNote: recording.id)
        #expect(!session.canDelete(recording.id))
        #expect(!session.canDelete(waiting.id))
        #expect(session.canDelete(other.id))
        session.showSample(phase: .idle)
        #expect(session.canDelete(recording.id))
    }

    // MARK: M3, the send path stopRecording now uses

    @Test func aSendOnANoteStillBeingWrittenUpIsQueuedAndKeptOnDisk() throws {
        let root = NoteStoreTests.temporaryRoot()
        let store = NoteStore(root: root)
        let session = DebriefSession(store: store)
        let note = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        #expect(note.processing)
        let maria = Recipient(name: "Maria", link: DeveloperLane.builtInLink)
        session.send(noteId: note.id, to: maria)
        #expect(session.queuedSends[note.id] == "Maria")
        #expect(NoteStore(root: root).note(note.id)?.pendingSend == maria)
    }

    @Test func onlyClaudeGetsANoteCutOffByACallWithoutATap() {
        #expect(DebriefSession.sendsWhenInterrupted(Recipient(name: RecipientStore.builtInName, link: DeveloperLane.builtInLink)))
        #expect(!DebriefSession.sendsWhenInterrupted(Recipient(name: "Maria", link: "sgi1.other.link")))
    }

    // MARK: M4, interrupted notes

    private func note(_ id: String, at seconds: TimeInterval, processing: Bool, attempts: Int? = nil) -> Note {
        var note = Note(id: id, createdAt: Date(timeIntervalSince1970: seconds),
                        run: DebriefRun(source: "Recorded here", localeId: "en-GB"), audioName: "audio.wav", processing: processing)
        note.resumeAttempts = attempts
        return note
    }

    @Test func onlyInterruptedNotesWithAudioAndNoTryYetAreResumedOldestFirst() {
        let notes = [
            note("newer", at: 200, processing: true),
            note("older", at: 100, processing: true),
            note("tried", at: 50, processing: true, attempts: 1),
            note("finished", at: 60, processing: false),
            note("silent", at: 70, processing: true),
        ]
        let ids = InterruptedNotes.toResume(notes) { $0 != "silent" }
        #expect(ids == ["older", "newer"])
    }

    @Test func aResumeTryIsWrittenDownAndClearedWhenTheNoteFinishes() throws {
        let root = NoteStoreTests.temporaryRoot()
        let store = NoteStore(root: root)
        let created = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        store.markResumeAttempt(created.id)
        let reopened = NoteStore(root: root)
        #expect(reopened.note(created.id)?.resumeAttempts == 1)
        #expect(InterruptedNotes.toResume(reopened.notes) { _ in true }.isEmpty)
        reopened.update(created.id, run: created.run, processing: false)
        #expect(NoteStore(root: root).note(created.id)?.resumeAttempts == nil)
    }

    @Test func anOldNoteWithoutTheFieldStillLoads() throws {
        let root = NoteStoreTests.temporaryRoot()
        let id = "20261101-090000-abcdef"
        let folder = root.appending(path: id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = """
        {"id":"\(id)","createdAt":"2026-11-01T09:00:00Z","processing":true,"audioName":"audio.m4a",
         "run":{"source":"Recorded here","localeId":"en-GB","sections":0,"debriefHasAllSections":false,"steps":[]}}
        """
        try Data(json.utf8).write(to: folder.appending(path: "note.json"))
        let store = NoteStore(root: root)
        let found = try #require(store.note(id))
        #expect(found.resumeAttempts == nil)
        #expect(found.processing)
    }

    // MARK: M5, the live-engine backup after a crash

    private func writeAudio(_ url: URL, settings: [String: Any], amplitude: Float) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<16_000 { samples[i] = amplitude * sin(Float(i) * 2 * .pi * 440 / 16_000) }
        try file.write(from: buffer)
    }

    @Test func aSilentRecordingIsRescuedFromALoudBackupOnly() throws {
        let pcm: [String: Any] = [AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: 16_000.0,
                                  AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                  AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let dir = FileManager.default.temporaryDirectory.appending(path: "rescue-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let wav = dir.appending(path: "audio.wav")
        let backup = dir.appending(path: "engine-backup.caf")
        try writeAudio(wav, settings: pcm, amplitude: 0)
        try writeAudio(backup, settings: pcm, amplitude: 0.5)
        let wavPeak = try TapBackup.loudest(in: wav)
        let backupPeak = try TapBackup.loudest(in: backup)
        #expect(wavPeak < 0.001)
        #expect(backupPeak > 0.4)
        #expect(TapBackup.shouldRescue(recordingPeak: wavPeak, backupPeak: backupPeak))
        #expect(!TapBackup.shouldRescue(recordingPeak: 0.3, backupPeak: backupPeak))
        #expect(!TapBackup.shouldRescue(recordingPeak: wavPeak, backupPeak: 0.0005))
        #expect(abs(try TapBackup.seconds(in: backup) - 1) < 0.01)
        #expect(TapBackup.isDuplicate(recordingSeconds: 10, backupSeconds: 10.5))
        #expect(!TapBackup.isDuplicate(recordingSeconds: 10, backupSeconds: 14))
    }

    // MARK: L1, no names in the diagnostics report

    @Test func diagnosticsLeaveOutHeadphoneAndContactNames() {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.microphoneCheck = "recorder loudest -30 dB; live engine peak 0.2000; input MicrophoneWired Joey's AirPods; rescued from the live audio after an interruption"
        run.steps = [StepRecord(name: "Debrief", outcome: .degraded, seconds: 0,
                                note: "Not written: the note was for Sam, who reads the transcript.")]
        let clean = Diagnostics.withoutContent(run)
        #expect(clean.microphoneCheck == "recorder loudest -30 dB; live engine peak 0.2000; input (names removed); rescued from the live audio after an interruption")
        #expect(!(clean.microphoneCheck ?? "").contains("AirPods"))
        #expect(clean.steps.first?.note == "Not written: the note was for a contact, who reads the transcript.")
    }
}

/// The speech language follows the person's preferred languages, not the region.
@Suite("Choosing the speech language")
struct LocalePickTests {
    static let supported = ["en-AU", "en-GB", "en-US", "en-ZA", "pt-BR", "pt-PT"]

    @Test func thePreferredLanguageWinsOverTheRegion() {
        #expect(LocalePick.pick(preferred: ["en-GB", "pt-PT"], supported: Self.supported, installed: ["en-GB", "pt-PT"]) == "en-GB")
        #expect(LocalePick.pick(preferred: ["pt-PT", "en-GB"], supported: Self.supported, installed: []) == "pt-PT")
    }

    @Test func aLanguageWithoutItsRegionPrefersAnInstalledOne() {
        #expect(LocalePick.pick(preferred: ["en-PT"], supported: Self.supported, installed: ["en-US"]) == "en-US")
        #expect(LocalePick.pick(preferred: ["en"], supported: Self.supported, installed: []) == "en-AU")
        #expect(LocalePick.pick(preferred: ["xx-YY", "pt_PT"], supported: Self.supported, installed: []) == "pt-PT")
        #expect(LocalePick.pick(preferred: ["xx"], supported: Self.supported, installed: []) == nil)
        // The device's region, when supported, before an installed one or the alphabet.
        #expect(LocalePick.pick(preferred: ["en"], supported: Self.supported, installed: ["en-US"], region: "GB") == "en-GB")
        #expect(LocalePick.pick(preferred: ["en-PT"], supported: Self.supported, installed: [], region: "PT") == "en-AU")
    }

    @Test func aRegionPickedLocaleIsMovedToThePreferredOneOnce() {
        let preferred = ["en-GB", "pt-PT"]
        #expect(LocalePick.replacement(for: "en-ZA", oldPick: "en-ZA", preferred: preferred, supported: Self.supported) == "en-GB")
        #expect(LocalePick.replacement(for: "en-GB", oldPick: "en-GB", preferred: preferred, supported: Self.supported) == nil)
        #expect(LocalePick.replacement(for: "pt-PT", oldPick: "en-ZA", preferred: preferred, supported: Self.supported) == nil)
        #expect(LocalePick.replacement(for: "pt-BR", oldPick: "pt-BR", preferred: preferred, supported: Self.supported) == "pt-PT")
        // Chosen by hand (not what the old rule picks): left alone.
        #expect(LocalePick.replacement(for: "en-ZA", oldPick: "en-AU", preferred: preferred, supported: Self.supported) == nil)
        #expect(LocalePick.replacement(for: "en-ZA", oldPick: nil, preferred: preferred, supported: Self.supported) == nil)
    }
}
