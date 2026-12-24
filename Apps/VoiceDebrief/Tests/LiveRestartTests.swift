import AVFoundation
import Foundation
import Testing
@testable import VoiceDebrief

/// A recorder that counts what is asked of it.
@MainActor
private final class CountingRecorder: VoiceRecording {
    var isRecording = false
    private(set) var asked: [String] = []
    func start(writingTo file: URL) async throws {
        try Data([1, 2, 3, 4]).write(to: file)
        isRecording = true
        asked.append("start")
    }
    func decibels() -> Double { -30 }
    func pause() { asked.append("pause") }
    func resume() -> Bool { asked.append("resume"); return true }
    func stop() { isRecording = false; asked.append("stop") }
}

/// Each start of the live words, so that the test can say what each one heard.
@MainActor
private final class Starts {
    var words: [@Sendable (String, String) -> Void] = []
    var starter: DebriefSession.LiveStarter {
        { _, words in self.words.append(words) }
    }
}

@Suite("Live words after the microphone changes")
@MainActor
struct LiveRestartTests {
    @Test func onlyAnEngineThatStoppedUnderARunningRecordingIsStartedAgain() {
        func wanted(recording: Bool = true, paused: Bool = false, stopping: Bool = false, silenced: Bool = false,
                    engineStopped: Bool = true) -> Bool {
            LiveRestart.wanted(recording: recording, paused: paused, stopping: stopping, silenced: silenced,
                               engineStopped: engineStopped)
        }
        #expect(wanted())
        #expect(!wanted(recording: false))
        #expect(!wanted(paused: true))
        #expect(!wanted(stopping: true))
        #expect(!wanted(silenced: true))
        #expect(!wanted(engineStopped: false))
    }

    @Test func theWordsGoOnAndTheRecorderIsNotTouched() async throws {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        let recorder = CountingRecorder()
        let starts = Starts()
        session.recorder = recorder
        session.liveStarter = starts.starter
        session.freeBytes = { 50_000_000_000 }

        await session.startRecording(localeId: "en-GB")
        let id = try #require(session.recordingNote)
        await session.liveStart?.value
        starts.words.first?("water the", "")
        for _ in 0..<500 where session.liveSettled.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        await session.restartLiveWords()
        await session.liveStart?.value
        #expect(starts.words.count == 2)
        starts.words.last?("plants", "")
        for _ in 0..<500 where session.liveSettled != "water the plants" { try await Task.sleep(for: .milliseconds(10)) }

        #expect(session.liveSettled == "water the plants")
        #expect(session.recordingNote == id)
        #expect(recorder.asked == ["start"])
        await session.discardRecording()
    }

    @Test func theLiveAudioGoesOnInTheSameFileInAnotherFormat() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tap-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        func second(at rate: Double) throws -> AVAudioPCMBuffer {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate)))
            buffer.frameLength = AVAudioFrameCount(rate)
            return buffer
        }
        let backup = TapBackup()
        let first = try second(at: 48_000)
        backup.open(url, format: first.format)
        backup.write(first)
        backup.write(try second(at: 16_000))
        #expect(backup.secondsWritten > 1.8)
        _ = backup.finish()
        #expect(try TapBackup.seconds(in: url) > 1.8)
    }
}
