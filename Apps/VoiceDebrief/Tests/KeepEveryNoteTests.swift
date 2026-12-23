import AVFoundation
import Foundation
import Testing
@testable import VoiceDebrief

/// Review fixes, 18 December 2026: a recording on the device is always in the library, a run that fails
/// gives the earlier work back, the live audio is kept when the recorder lost the microphone part-way, and a
/// voice note takes the microphone back from anything else listening.
@Suite("Keep every note")
@MainActor
struct KeepEveryNoteTests {
    private static func transcript(_ text: String, locale: String = "en-GB") -> Transcript {
        Transcript(localeId: locale, lines: [TranscriptLine(startMs: 0, endMs: 900, text: text)])
    }

    // MARK: Audio with no readable note.json

    @Test func audioWithNoNoteIsRecoveredIntoTheLibrary() throws {
        let root = NoteStoreTests.temporaryRoot()
        let folder = root.appending(path: "20261218-101500-abc123", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3, 4]).write(to: folder.appending(path: "audio.m4a"))

        let store = NoteStore(root: root)
        let note = try #require(store.note("20261218-101500-abc123"))
        #expect(note.audioName == "audio.m4a")
        #expect(note.processing)
        #expect(note.run.source.hasPrefix("Recovered"))
        #expect(store.audioURL(for: note.id) != nil)
        // Written down, so the next opening reads it like any other note.
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "note.json").path))
        #expect(NoteStore(root: root).note(note.id)?.audioName == "audio.m4a")
    }

    @Test func anUnreadableNoteIsMovedAsideNotDeleted() throws {
        let root = NoteStoreTests.temporaryRoot()
        let folder = root.appending(path: "20261218-101600-def456", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([9, 9]).write(to: folder.appending(path: "audio.wav"))
        try Data("{ not json".utf8).write(to: folder.appending(path: "note.json"))

        let store = NoteStore(root: root)
        #expect(store.note("20261218-101600-def456") != nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let aside = try #require(names.first { $0.hasPrefix("note-unreadable-") })
        #expect(try Data(contentsOf: folder.appending(path: aside)) == Data("{ not json".utf8))
    }

    @Test func aFolderWithNoAudioIsNotANote() throws {
        let root = NoteStoreTests.temporaryRoot()
        let folder = root.appending(path: "20261218-101700-0a0a0a", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appending(path: "picture.jpg"))
        #expect(NoteStore(root: root).notes.isEmpty)
    }

    @Test func theNotesOwnAudioIsRecoveredFirst() {
        #expect(NoteStore.recoverableAudio(in: ["live-audio.caf", "audio.wav", "picture.jpg"]) == "audio.wav")
        #expect(NoteStore.recoverableAudio(in: ["picture.jpg", "audio-read.wav", "engine-backup.caf"]) == "audio-read.wav")
        #expect(NoteStore.recoverableAudio(in: ["engine-backup.caf", "note-unreadable-a.json"]) == "engine-backup.caf")
        #expect(NoteStore.recoverableAudio(in: ["picture.jpg", "note.json", ".DS_Store"]) == nil)
    }

    // MARK: Running a note again

    private func noteWithWork(_ store: NoteStore) throws -> Note {
        let note = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        var run = note.run
        run.transcript = Self.transcript("Ring the plumber on Friday.")
        run.debrief = "## Key points\n- Plumber.\n\n## Actions\n- [me] ring the plumber\n\n## In one sentence\nRing the plumber.\n"
        store.update(note.id, run: run, processing: false)
        store.setFixes(note.id, ["plumber": "Plumber"])
        store.setClean(note.id, CleanText(passages: [], madeAt: Date(timeIntervalSince1970: 0), glossaryWords: [],
                                          contextSize: nil, finished: true))
        return try #require(store.note(note.id))
    }

    @Test func aRunWithNoWordsGivesTheEarlierWorkBack() throws {
        let root = NoteStoreTests.temporaryRoot()
        let store = NoteStore(root: root)
        let before = try noteWithWork(store)

        // What reprocess and the pipeline do: keep it aside, then write the new, empty run.
        store.keepEarlierRun(before.id)
        var fresh = DebriefRun(source: before.run.source, localeId: "pt-PT")
        store.update(before.id, run: fresh, processing: true)
        #expect(store.note(before.id)?.fixes == nil)
        // Kept on disk while the new run is under way, so a crash does not lose it either.
        #expect(NoteStore(root: root).note(before.id)?.earlier?.run.transcript == before.run.transcript)

        fresh.steps = [StepRecord(name: "Transcript", outcome: .failed, seconds: 0.4, note: "The speech model for pt-PT is not on this device.")]
        store.update(before.id, run: fresh, processing: false)
        store.settleEarlierRun(before.id)

        let after = try #require(NoteStore(root: root).note(before.id))
        #expect(after.run.transcript == before.run.transcript)
        #expect(after.run.debrief == before.run.debrief)
        #expect(after.fixes == before.fixes)
        #expect(after.clean == before.clean)
        #expect(after.earlier == nil)
        let step = try #require(after.run.steps.last)
        #expect(step.name == "Run again")
        #expect(step.outcome == .failed)
        #expect(step.note.contains("pt-PT is not on this device"))
    }

    @Test func aRunThatFindsWordsReplacesTheEarlierWork() throws {
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let before = try noteWithWork(store)
        store.keepEarlierRun(before.id)
        var fresh = DebriefRun(source: before.run.source, localeId: "en-US")
        fresh.transcript = Self.transcript("Ring the plumber on Friday, please.", locale: "en-US")
        fresh.debrief = "## Key points\n- Friday."
        store.update(before.id, run: fresh, processing: false)
        store.settleEarlierRun(before.id)
        let after = try #require(store.note(before.id))
        #expect(after.run == fresh)
        #expect(after.earlier == nil)
        #expect(after.fixes == nil)
    }

    @Test func aNoteWithNothingYetKeepsNothingAside() throws {
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let note = try #require(store.create(audioAt: try NoteStoreTests.audioFile(), source: "Recorded here", localeId: "en-GB"))
        store.keepEarlierRun(note.id)
        #expect(store.note(note.id)?.earlier == nil)
    }

    @Test func runningAgainTwiceKeepsOnlyOneRunAgainStep() {
        var earlier = DebriefRun(source: "Recorded here", localeId: "en-GB")
        earlier.transcript = Self.transcript("Hello.")
        earlier.steps = [StepRecord(name: "Run again", outcome: .failed, seconds: 0, note: "before")]
        let kept = EarlierRun.settle(new: DebriefRun(source: "Recorded here", localeId: "fr-FR"),
                                     earlier: EarlierRun(run: earlier, clean: nil, fixes: nil))
        #expect(kept?.run.steps.filter { $0.name == "Run again" }.count == 1)
        #expect(kept?.run.steps.last?.note.contains("no words were found") == true)
    }

    // MARK: The live audio when the recorder lost the microphone

    @Test func theBackupIsKeptWhenTheRecorderDroppedOutPartWay() {
        // Silent backup: nothing to keep, whatever happened.
        #expect(TapBackup.keep(recorderLoudest: -160, recorderDroppedOut: true, backupPeak: 0.0005,
                               recordingSeconds: 10, backupSeconds: 10) == .discard)
        // The recorder wrote only zeros: the backup becomes the note's audio, as before.
        #expect(TapBackup.keep(recorderLoudest: -160, recorderDroppedOut: false, backupPeak: 0.2,
                               recordingSeconds: 10, backupSeconds: 10) == .replace)
        // The recorder had sound and never dropped out: the backup adds nothing.
        #expect(TapBackup.keep(recorderLoudest: -20, recorderDroppedOut: false, backupPeak: 0.2,
                               recordingSeconds: 10, backupSeconds: 10) == .discard)
        // Loud at first, then silent: the case that used to delete the only copy of the tail.
        #expect(TapBackup.keep(recorderLoudest: -20, recorderDroppedOut: true, backupPeak: 0.2,
                               recordingSeconds: 60, backupSeconds: 59) == .replaceKeepingRecording)
        // The backup started late or stopped early: both files are kept, the recorder's stays the audio.
        #expect(TapBackup.keep(recorderLoudest: -20, recorderDroppedOut: true, backupPeak: 0.2,
                               recordingSeconds: 60, backupSeconds: 30) == .keepBeside)
        #expect(TapBackup.keep(recorderLoudest: -20, recorderDroppedOut: true, backupPeak: 0.2,
                               recordingSeconds: nil, backupSeconds: 30) == .keepBeside)
    }

    @Test func theBackupBecomesTheAudioEvenWhenTheRecorderLeftNoFile() throws {
        let pcm: [String: Any] = [AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: 16_000.0,
                                  AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                  AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let dir = FileManager.default.temporaryDirectory.appending(path: "keep-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let backup = dir.appending(path: "engine-backup.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: backup, settings: pcm, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
            buffer.frameLength = 16_000
            let samples = try #require(buffer.floatChannelData?[0])
            for i in 0..<16_000 { samples[i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 16_000) }
            try file.write(from: buffer)
        }
        let target = dir.appending(path: "audio.wav")
        #expect(!FileManager.default.fileExists(atPath: target.path))
        try TapBackup.replace(target, with: backup)
        let seconds = try TapBackup.seconds(in: target)
        let peak = try TapBackup.loudest(in: target)
        #expect(abs(seconds - 1) < 0.01)
        #expect(peak > 0.4)
    }

    @Test func theKeptLiveAudioIsNotTheNameThePipelineClearsAway() {
        #expect(TapBackup.keptName != "engine-backup.caf")
        // A kept file is never taken for the note's own audio when a folder is recovered.
        #expect(NoteStore.recoverableAudio(in: [TapBackup.keptName, TapBackup.recorderCopyName, "audio.m4a"]) == "audio.m4a")
    }

    // MARK: Start and stop

    @Test func aFinishWithNothingRecordingSaysNothing() async {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        let id = await session.stopRecording()
        #expect(id == nil)
        // It used to say "Nothing was recorded." after a recording that had been kept.
        #expect(session.phase == .idle)
    }

    // MARK: The microphone goes to a recording

    @Test func aRecordingStopsWhoeverHoldsTheMicrophone() async {
        let turn = MicrophoneTurn()
        let field = UUID()
        var stopped = false
        let took = turn.take(field, stop: {
            stopped = true
            turn.giveBack(field)
        })
        #expect(took)
        await turn.takeBackForRecording()
        #expect(stopped)
        #expect(turn.holder == nil)
    }

    @Test func aHolderWithNoWayToStopStillLosesTheTurn() async {
        let turn = MicrophoneTurn()
        let speaker = UUID(), field = UUID()
        #expect(turn.take(speaker))
        await turn.takeBackForRecording()
        #expect(turn.holder == nil)
        #expect(turn.take(field))
    }

    @Test func aTurnGivenBackForgetsHowToStop() async {
        let turn = MicrophoneTurn()
        let field = UUID(), other = UUID()
        var stops = 0
        let took = turn.take(field, stop: { stops += 1 })
        #expect(took)
        turn.giveBack(field)
        #expect(turn.take(other))
        await turn.takeBackForRecording()
        #expect(stops == 0)
    }
}
