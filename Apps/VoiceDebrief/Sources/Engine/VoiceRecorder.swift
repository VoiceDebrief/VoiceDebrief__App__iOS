import AVFoundation
import Foundation

enum RecorderError: LocalizedError {
    case denied
    case failed

    var errorDescription: String? {
        switch self {
        case .denied: return "The microphone is not allowed. Allow it for VoiceDebrief in Settings."
        case .failed: return "Recording could not start."
        }
    }
}

/// Records a voice note straight into its place in the library, as 16 kHz mono WAV: a form that
/// can be recovered if the app dies before the file is closed (see WAVRepair).
@MainActor
final class VoiceRecorder {
    private var recorder: AVAudioRecorder?

    var isRecording: Bool { recorder?.isRecording ?? false }

    /// True from the moment a voice note starts recording until it stops, for anything else that would
    /// take the audio session (playback, the Lab): changing it during a recording leaves a file of silence.
    static private(set) var noteRecording = false

    func start(writingTo file: URL) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw RecorderError.denied }
        let session = AVAudioSession.sharedInstance()
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            Self.noteRecording = true
            let made = try AVAudioRecorder(url: file, settings: settings)
            made.isMeteringEnabled = true
            guard made.record() else { throw RecorderError.failed }
            recorder = made
        } catch {
            // Nothing is recording: let go of the flag and the audio session, or playback, dictation and the
            // Lab would go on refusing ("Finish the recording first") until the next recording that worked.
            Self.noteRecording = false
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    /// How loud the microphone is now, from 0 (silence) to 1. Zero when not recording.
    func level() -> Double { VoiceRecorder.level(decibels: decibels()) }

    /// The meter's last reading in decibels: 0 is full scale, a quiet room is about -60, and -160 is
    /// nothing at all reaching the microphone.
    func decibels() -> Double {
        guard let recorder, recorder.isRecording else { return -160 }
        recorder.updateMeters()
        return Double(recorder.averagePower(forChannel: 0))
    }

    /// The meter's decibels (0 is full scale, about -55 is a quiet room) as 0 to 1, on a curve, so that
    /// ordinary speech sits in the middle instead of near the top (the owner: "it almost looks maxed out").
    nonisolated static func level(decibels: Double) -> Double {
        guard decibels.isFinite else { return 0 }
        let linear = min(1, max(0, (decibels + 55) / 55))
        return linear * linear
    }

    /// Pauses writing; the file stays open and resume carries on in the same file.
    func pause() { recorder?.pause() }
    /// Carries on writing after a pause.
    func resume() { _ = recorder?.record() }

    /// Stops and closes the file.
    func stop() {
        recorder?.stop()
        recorder = nil
        Self.noteRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
