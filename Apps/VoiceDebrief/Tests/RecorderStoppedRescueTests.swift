import AVFoundation
import Foundation
import Testing
@testable import VoiceDebrief

/// Real audio files, invented tones: the recorder's, and the live audio that goes on after it stops.
private enum Tone {
    static var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)! }

    static func buffer(seconds: Double, amplitude: Float) throws -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(seconds * 16_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for i in 0..<Int(frames) { samples[i] = amplitude * sin(Float(i) * 2 * .pi * 440 / 16_000) }
        return buffer
    }

    static func write(_ url: URL, seconds: Double) throws {
        let pcm: [String: Any] = [AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: 16_000.0,
                                  AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                  AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: pcm, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer(seconds: seconds, amplitude: 0.5))
    }
}

@MainActor
private final class StoppableRecorder: VoiceRecording {
    var isRecording = true
    var resumes = true
    private(set) var resumeCalls = 0
    func start(writingTo file: URL) async throws { isRecording = true }
    func decibels() -> Double { -30 }
    func pause() { isRecording = false }
    func resume() -> Bool {
        resumeCalls += 1
        if resumes { isRecording = true }
        return resumes
    }
    func stop() { isRecording = false }
}

@Suite("A recorder that stopped while the live audio goes on")
@MainActor
struct RecorderStoppedRescueTests {
    @MainActor private struct Take {
        let session: DebriefSession
        let recorder: StoppableRecorder
        let id: String
        var folder: URL { session.store.folderURL(for: id) }

        /// One reading of the level loop, after the engine has written `seconds` of a silent room.
        func read(times: Int, writing seconds: Double = 0) throws {
            for _ in 0..<times {
                if seconds > 0 { session.liveBackup.write(try Tone.buffer(seconds: seconds, amplitude: 0)) }
                session.pushLevel()
            }
        }
    }

    /// Ten seconds into a recording: a second in the recorder's file, and a second of live audio that started late.
    private static func take(free: @escaping () -> Int64? = { 50_000_000_000 }) throws -> Take {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        let recorder = StoppableRecorder()
        session.recorder = recorder
        session.freeBytes = free
        session.liveStarter = { _, _ in }
        session.deliver = { _, _, _ in }
        let (note, audio) = try #require(session.store.begin(source: "Recorded here", localeId: "en-GB"))
        try Tone.write(audio, seconds: 1)
        session.showSample(phase: .recording(since: Date().addingTimeInterval(-10)), recordingNote: note.id)
        session.liveBackup.open(audio.deletingLastPathComponent().appending(path: "engine-backup.caf"), format: Tone.format)
        session.liveBackup.write(try Tone.buffer(seconds: 1, amplitude: 0.5))
        // The meter has read sound once.
        session.pushLevel()
        return Take(session: session, recorder: recorder, id: note.id)
    }

    @Test func itGoesOnWhileTheLiveAudioGrowsAndFinishesWhenThatStopsToo() async throws {
        let take = try Self.take()
        take.recorder.isRecording = false
        try take.read(times: DebriefSession.samplesBeforeStopped * 3, writing: 0.1)
        #expect(take.session.recorderStop == nil)
        #expect(take.session.recordingNote == take.id)
        #expect(take.session.notice == DebriefSession.liveAudioNotice)
        #expect(take.session.liveBackup.url?.lastPathComponent == TapBackup.keptName)

        try take.read(times: DebriefSession.samplesBeforeStopped)
        await take.session.recorderStop?.value
        #expect(take.session.recordingNote == nil)
        #expect(take.session.notice?.hasPrefix("The recording stopped by itself") == true)

        // The recorder's second, then all of the live audio (1 s and 36 readings of 0.1 s). Both originals kept.
        let audio = try #require(take.session.store.audioURL(for: take.id))
        #expect(abs(try TapBackup.seconds(in: audio) - 5.6) < 0.3)
        let original = take.folder.appending(path: TapBackup.recorderCopyName)
        #expect(abs(try TapBackup.seconds(in: original) - 1) < 0.05)
        #expect(FileManager.default.fileExists(atPath: take.folder.appending(path: TapBackup.keptName).path))
    }

    @Test func aFullDeviceFinishesItEvenWhileTheLiveAudioGrows() async throws {
        let take = try Self.take(free: { 0 })
        take.recorder.isRecording = false
        try take.read(times: DebriefSession.samplesBeforeStopped, writing: 0.1)
        await take.session.recorderStop?.value
        #expect(take.session.recordingNote == nil)
        #expect(take.session.store.note(take.id) != nil)
    }

    @Test func aRecorderThatWillNotCarryOnIsNotAskedAgain() async throws {
        let take = try Self.take()
        take.recorder.resumes = false
        await take.session.pauseRecording()
        await take.session.resumeRecording()
        #expect(take.session.recordingNote == take.id)
        #expect(take.session.notice == DebriefSession.liveAudioNotice)
        await take.session.pauseRecording()
        await take.session.resumeRecording()
        #expect(take.recorder.resumeCalls == 1)
        await take.session.discardRecording()
    }

    @Test func aDiscardDuringAFinishKeepsTheNoteAndAnotherRecordingCanStart() async throws {
        let take = try Self.take()
        let stopping = Task { await take.session.stopRecording() }
        let discarding = Task { await take.session.discardRecording() }
        _ = await stopping.value
        await discarding.value
        #expect(take.session.store.note(take.id) != nil)
        // After it too: the saved note is not the one being recorded.
        await take.session.discardRecording()
        #expect(take.session.store.note(take.id) != nil)
        await take.session.startRecording(localeId: "en-GB")
        #expect(take.session.recordingNote != nil)
        await take.session.discardRecording()
    }

    @Test func aTakeOnLiveAudioIsJoinedAndEveryOtherIsDealtWithAsBefore() {
        func keep(backup: Double, take: Double?, loudest: Double = -20, peak: Float = 0.2, recording: Double? = 60) -> TapBackup.Keep {
            TapBackup.keep(recorderLoudest: loudest, recorderDroppedOut: true, backupPeak: peak,
                           recordingSeconds: recording, backupSeconds: backup, takeSeconds: take)
        }
        // Never one in the other's place, however long the live audio is and however quiet.
        #expect(keep(backup: 199, take: 200) == .join)
        #expect(keep(backup: 140, take: 200) == .join)
        #expect(keep(backup: 140, take: 200, peak: 0.0005) == .join)
        #expect(keep(backup: 30, take: 61) == .join)
        #expect(keep(backup: 30, take: 61, recording: nil) == .keepBeside)
        // A recorder that wrote only zeros is rescued as it always was.
        #expect(keep(backup: 199, take: 200, loudest: -160) == .replace)
        // Not on live audio: the rules from before.
        #expect(keep(backup: 59, take: nil) == .replaceKeepingRecording)
        #expect(keep(backup: 30, take: nil) == .keepBeside)
        #expect(keep(backup: 59, take: nil, loudest: -160) == .replace)
        #expect(keep(backup: 59, take: nil, peak: 0.0005) == .discard)
    }

    private static func folder(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func aTakeNeverStoppedIsMadeFromBothAndBothAreKept() throws {
        let dir = try Self.folder("killed")
        let recording = dir.appending(path: "audio.wav")
        let live = dir.appending(path: TapBackup.keptName)
        try Tone.write(recording, seconds: 4)
        // It started late: shorter than the recorder's file, and it goes on a second past where that stopped.
        try Tone.write(live, seconds: 3)
        try "2.0".write(to: dir.appending(path: TapBackup.fromName), atomically: true, encoding: .utf8)
        #expect(TapBackup.recover(recording: recording) == .joined)
        // Four seconds, then the last three of the live audio (one past the stop, and two more).
        #expect(abs(try TapBackup.seconds(in: recording) - 7) < 0.05)
        #expect(abs(try TapBackup.seconds(in: dir.appending(path: TapBackup.recorderCopyName)) - 4) < 0.05)
        #expect(FileManager.default.fileExists(atPath: live.path))
    }

    @Test func liveAudioThatCannotBeReadIsKeptAndSaidToBeApart() throws {
        let dir = try Self.folder("unreadable")
        let recording = dir.appending(path: "audio.wav")
        let live = dir.appending(path: TapBackup.keptName)
        try Tone.write(recording, seconds: 1)
        try Data([1, 2, 3]).write(to: live)
        #expect(TapBackup.recover(recording: recording) == .keptApart)
        #expect(throws: (any Error).self) { try TapBackup.join(recording, tailOf: live, seconds: 2) }
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "audio-joined.wav").path))
        #expect(abs(try TapBackup.seconds(in: recording) - 1) < 0.05)
        #expect(try Data(contentsOf: live) == Data([1, 2, 3]))
    }

    @Test func aLeftoverBackupThatAddsNothingIsLeftToThePipeline() throws {
        let dir = try Self.folder("healthy")
        let recording = dir.appending(path: "audio.wav")
        let engine = dir.appending(path: "engine-backup.caf")
        try Tone.write(recording, seconds: 3)
        try Tone.write(engine, seconds: 3)
        #expect(TapBackup.recover(recording: recording) == .nothing)
        #expect(FileManager.default.fileExists(atPath: engine.path))
        // One that reaches past the recording is joined on.
        try Tone.write(engine, seconds: 8)
        #expect(TapBackup.recover(recording: recording) == .joined)
        #expect(abs(try TapBackup.seconds(in: recording) - 10) < 0.05)
    }

    @Test func aRecorderThatAlsoWroteSilenceIsFollowedByAllTheLiveAudio() {
        // It only stopped: what its file lacks, and two seconds.
        #expect(TapBackup.tailSeconds(take: 200, recording: 60, backup: 199, recorderDroppedOut: false) == 142)
        #expect(TapBackup.tailSeconds(take: 60, recording: 61, backup: 60, recorderDroppedOut: false) == 2)
        // It wrote silence and then stopped: what was said meanwhile is only in the live audio.
        #expect(TapBackup.tailSeconds(take: 200, recording: 60, backup: 199, recorderDroppedOut: true) == 199)
    }

    @Test func theJoinIsTheRecordingThenTheEndOfTheBackup() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "join-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let recording = dir.appending(path: "audio.wav")
        let backup = dir.appending(path: "live-audio.caf")
        try Tone.write(recording, seconds: 1)
        try Tone.write(backup, seconds: 3)
        try TapBackup.join(recording, tailOf: backup, seconds: 2)
        #expect(abs(try TapBackup.seconds(in: recording) - 3) < 0.05)
        #expect(abs(try TapBackup.seconds(in: backup) - 3) < 0.05)
    }

    @Test func theCopySetAsideGoesBackOnlyOverAShorterFile() throws {
        let dir = try Self.folder("aside")
        let file = dir.appending(path: "audio.wav")
        let first = Data(repeating: 1, count: 20_000)

        // No shorter than it was, whatever it holds: the recording stands and the copy goes.
        try first.write(to: file)
        RecorderFile.setAside(file)
        try Data(repeating: 2, count: 25_000).write(to: file)
        #expect(!RecorderFile.settle(file))
        #expect(try Data(contentsOf: file).count == 25_000)
        #expect(!FileManager.default.fileExists(atPath: RecorderFile.aside(for: file).path))

        // Begun again: the first is put back, the second kept beside it.
        try first.write(to: file)
        RecorderFile.setAside(file)
        try Data(repeating: 3, count: 100).write(to: file)
        #expect(RecorderFile.settle(file))
        #expect(try Data(contentsOf: file) == first)
        #expect(try Data(contentsOf: dir.appending(path: RecorderFile.afreshName)).count == 100)
    }
}
