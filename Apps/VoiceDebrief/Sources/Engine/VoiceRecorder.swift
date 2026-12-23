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

/// What the session needs from a recorder, so that tests can stand one in.
@MainActor
protocol VoiceRecording: AnyObject {
    var isRecording: Bool { get }
    func start(writingTo file: URL) async throws
    func decibels() -> Double
    func pause()
    /// False when it could not carry on: nothing more is being written.
    func resume() -> Bool
    func stop()
}

/// How much room there is for a recording. About 2 MB a minute for the recording, and about 6 MB a minute
/// more for the live audio kept beside it while it is being made.
enum StorageRoom {
    /// Less than this is no room at all: a recording is not started.
    static let noRoomBytes: Int64 = 20_000_000
    /// Less than this is little (about an hour): the recording starts, with a warning.
    static let littleBytes: Int64 = 500_000_000

    enum Verdict: Equatable { case enough, little, none }

    /// Unknown is not a reason to refuse a recording.
    static func verdict(free: Int64?) -> Verdict {
        guard let free else { return .enough }
        if free < noRoomBytes { return .none }
        return free < littleBytes ? .little : .enough
    }

    /// The free space iOS would give this app for something the person asked for, or nil when not known.
    static func free() -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? URL.documentsDirectory.resourceValues(forKeys: keys) else { return nil }
        // The larger of the two: some volumes answer zero for the first.
        return [values.volumeAvailableCapacityForImportantUsage, values.volumeAvailableCapacity.map { Int64($0) }]
            .compactMap { $0 }.max()
    }
}

/// A copy of the recorder's file, set aside before a paused recording carries on. `AVAudioRecorder.record()`
/// on a recorder that stopped while paused begins its file again, over what was recorded. A recording that
/// carried on still begins, after the header, with what was set aside; one that began again does not. The
/// copy takes no extra space until the two differ (APFS).
enum RecorderFile {
    static let asideName = "recorder-before-resume.wav"
    /// A file that began again, kept beside the one put back.
    static let afreshName = "recorder-after-resume.wav"
    /// Apple's recorder pads its header to this: the lengths in it change as the file is written.
    static let headerBytes = 4096

    static func aside(for file: URL) -> URL { file.deletingLastPathComponent().appending(path: asideName) }

    static func setAside(_ file: URL) {
        settle(file)
        try? FileManager.default.copyItem(at: file, to: aside(for: file))
    }

    static func isShorterThanAside(_ file: URL) -> Bool {
        guard let kept = size(of: aside(for: file)) else { return false }
        return (size(of: file) ?? 0) < kept
    }

    /// Removes the copy if the file still holds all of it; otherwise puts the copy back as the recording and
    /// keeps the other file beside it. Deletes nothing that is not also in the file.
    static func settle(_ file: URL) {
        let manager = FileManager.default
        let copy = aside(for: file)
        guard manager.fileExists(atPath: copy.path) else { return }
        if file.holdsAll(of: copy, from: headerBytes) {
            try? manager.removeItem(at: copy)
            return
        }
        let afresh = file.deletingLastPathComponent().appending(path: afreshName)
        do {
            if manager.fileExists(atPath: file.path) { try manager.moveItem(at: file, to: afresh) }
            try manager.moveItem(at: copy, to: file)
            WAVRepair.repair(fileAt: file)
        } catch {
            // Both stay where they are.
        }
    }

    private static func size(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }
}

private extension URL {
    /// Whether this file has the same bytes as `other` from `offset` to the end of `other`.
    func holdsAll(of other: URL, from offset: Int) -> Bool {
        guard let mine = try? FileHandle(forReadingFrom: self), let theirs = try? FileHandle(forReadingFrom: other) else { return false }
        defer { try? mine.close(); try? theirs.close() }
        do {
            try mine.seek(toOffset: UInt64(offset))
            try theirs.seek(toOffset: UInt64(offset))
            while let expected = try theirs.read(upToCount: 65_536), !expected.isEmpty {
                guard try mine.read(upToCount: expected.count) == expected else { return false }
            }
            return true
        } catch {
            return false
        }
    }
}

/// Records a voice note straight into its place in the library, as 16 kHz mono WAV: a form that
/// can be recovered if the app dies before the file is closed (see WAVRepair).
@MainActor
final class VoiceRecorder: VoiceRecording {
    private var recorder: AVAudioRecorder?
    private var file: URL?
    /// The recorder's time when it was paused; zero if it gave none.
    private var pausedAt: TimeInterval = 0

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
            self.file = file
            pausedAt = 0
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
    func pause() {
        recorder?.pause()
        pausedAt = recorder?.currentTime ?? 0
    }

    /// Carries on writing after a pause; false when it could not, leaving what was recorded as it was.
    func resume() -> Bool {
        guard let recorder, let file else { return false }
        // A recorder stopped while paused has lost its time: `record()` would begin its file again.
        if pausedAt > 0, recorder.currentTime < pausedAt - 0.5 { return false }
        RecorderFile.setAside(file)
        guard recorder.record() else { return false }
        if RecorderFile.isShorterThanAside(file) {
            recorder.stop()
            RecorderFile.settle(file)
            return false
        }
        return true
    }

    /// Stops and closes the file.
    func stop() {
        recorder?.stop()
        recorder = nil
        if let file { RecorderFile.settle(file) }
        file = nil
        Self.noteRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
