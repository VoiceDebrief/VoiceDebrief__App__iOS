import Foundation
import Testing
@testable import VoiceDebrief

/// A recorder with no microphone: it writes a second of silence as a real WAV.
@MainActor
private final class SilentRecorder: VoiceRecording {
    var isRecording = false
    func start(writingTo file: URL) async throws {
        try SampleData.silence(seconds: 1).write(to: file)
        isRecording = true
    }
    func decibels() -> Double { -30 }
    func pause() { isRecording = false }
    func resume() -> Bool { isRecording = true; return true }
    func stop() { isRecording = false }
}

@Suite("A device without Apple's speech model")
@MainActor
struct NoSpeechModelTests {
    @Test func itCanRecordWithNoLanguageAndSaysWhatItCannotDo() {
        #expect(SpeechReach.canRecord(localeId: "", canTranscribe: false))
        #expect(!SpeechReach.canRecord(localeId: "", canTranscribe: true))
        #expect(SpeechReach.canRecord(localeId: "en-GB", canTranscribe: true))
        #expect(SpeechReach.message(device: "iPad").contains("no transcript"))
        #expect(!WorkPlaceText.afterStop(.ready, canTranscribe: false).contains("then transcribed"))
        #expect(WorkPlaceText.onDevice(recording: true, working: nil, tier: nil, canTranscribe: false) == "Recording the audio")
    }

    @Test func aRecordingIsKeptAndMarkedNotTranscribed() async throws {
        let session = DebriefSession(store: NoteStore(root: NoteStoreTests.temporaryRoot()))
        session.recorder = SilentRecorder()
        session.freeBytes = { 50_000_000_000 }
        session.keepScreenOn = { _ in }
        session.canTranscribe = { false }
        session.transcribe = { _, _, _ in throw TranscribeError.unavailable }

        await session.startRecording(localeId: "")
        let id = try #require(session.recordingNote)
        #expect(session.liveNote == SpeechReach.noLiveWords)
        #expect(await session.stopRecording() == id)
        for _ in 0..<500 where session.isProcessing || !session.waiting.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        let note = try #require(session.store.note(id))
        #expect(note.transcriptFailure == TranscribeError.unavailable.localizedDescription)
        #expect(session.store.audioURL(for: id) != nil)
    }
}
