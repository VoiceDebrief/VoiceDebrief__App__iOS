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

    @Test func theRescueChoosesOrJoinsSoThatNeitherEndIsLost() {
        func keep(backup: Double, take: Double, peak: Float = 0.2) -> TapBackup.Keep {
            TapBackup.keep(recorderLoudest: -20, recorderDroppedOut: true, backupPeak: peak,
                           recordingSeconds: 60, backupSeconds: backup, takeSeconds: take)
        }
        // Live audio from the start: it is the whole take.
        #expect(keep(backup: 199, take: 200) == .replaceKeepingRecording)
        // It started late: longer than the recorder's file, and still not the start of the take.
        #expect(keep(backup: 140, take: 200) == .join)
        // What followed was quiet: still kept.
        #expect(keep(backup: 140, take: 200, peak: 0.0005) == .join)
        // The recorder's file is the whole take: the rule for a dropout, as before.
        #expect(keep(backup: 30, take: 61) == .keepBeside)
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

    @Test func aFileBegunAgainIsReplacedByTheCopySetAside() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "aside-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: "audio.wav")
        let first = Data(repeating: 1, count: 20_000)

        // Carried on: the file still begins with what was set aside, and the copy goes.
        try first.write(to: file)
        RecorderFile.setAside(file)
        try (first + Data(repeating: 2, count: 5_000)).write(to: file)
        RecorderFile.settle(file)
        #expect(try Data(contentsOf: file).count == 25_000)
        #expect(!FileManager.default.fileExists(atPath: RecorderFile.aside(for: file).path))

        // Begun again, even longer than before: the first is put back, the second kept beside it.
        try first.write(to: file)
        RecorderFile.setAside(file)
        try Data(repeating: 3, count: 30_000).write(to: file)
        RecorderFile.settle(file)
        #expect(try Data(contentsOf: file) == first)
        #expect(try Data(contentsOf: dir.appending(path: RecorderFile.afreshName)).count == 30_000)
    }
}
