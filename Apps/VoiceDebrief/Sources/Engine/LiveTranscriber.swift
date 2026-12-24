import AVFoundation
import Foundation
import Speech

/// The words as they are spoken, shown while a note is being recorded. A preview only: when the
/// recording stops, the transcript is made again from the recorded file, which is what is kept.
/// If anything here fails, the recording carries on without a preview.
final class LiveTranscriber: @unchecked Sendable {
    enum Failure: LocalizedError {
        case unsupportedLocale
        case noFormat
        case noInput

        var errorDescription: String? {
            switch self {
            case .unsupportedLocale: return "the speech model does not support this language"
            case .noFormat: return "the speech model gave no audio format"
            case .noInput: return "there is no microphone input"
            }
        }
    }

    private let engine = AVAudioEngine()
    private let converter = BufferConverter()
    /// What the engine itself hears, written to a file while a note records: the recording's safety net.
    let backup = TapBackup()
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    private var tapped = false
    /// The microphone was asked for and nothing has stopped it here since, whether or not it opened: a restart
    /// that came before a Bluetooth microphone was ready is tried again at the next change.
    private var wanted = false
    /// Goes up on every stop, so a start that was still waiting (for a model download, say) when
    /// the recording stopped knows not to switch the microphone on afterwards. Read and changed only
    /// under `lock`, as is everything a stop takes apart: a start and a stop run on different threads.
    private var generation = 0
    private let lock = NSLock()

    /// What a caller that launches `start` in a task of its own reads before launching it, and hands to
    /// `start`: a stop made before the task first runs then still counts.
    var token: Int { lock.withLock { generation } }

    /// True when the microphone was asked for and the engine is not running, with nothing having stopped it
    /// here: iOS stops an `AVAudioEngine` by itself when the audio hardware changes (headphones in or out).
    var stoppedByItself: Bool { lock.withLock { wanted && !engine.isRunning } }

    /// Runs `body` only if nothing has stopped the listener since `token` was read, and holds off a stop
    /// until it has finished. False when it was not run.
    @discardableResult
    func ifCurrent(_ token: Int, _ body: () throws -> Void) rethrows -> Bool {
        try lock.withLock {
            guard token == generation else { return false }
            try body()
            return true
        }
    }

    /// Starts listening. `onText` gets the settled text so far and the part that may still change.
    /// `onDownload` is called before Apple's speech model is downloaded, which can take minutes. After a
    /// stop, a start that was still waiting returns without opening the microphone or the backup file.
    func start(localeId: String, backupTo backupURL: URL? = nil, generation asked: Int? = nil,
               onText: @escaping @Sendable (String, String) -> Void,
               onDownload: @Sendable () async -> Void = {}) async throws {
        let mine = asked ?? token
        guard mine == token else { return }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeId)) else {
            throw Failure.unsupportedLocale
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            await onDownload()
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw Failure.noFormat
        }

        guard mine == token else { return }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()

        let results = Task {
            var settled = ""
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    // Apple's live model marks some sounds with tags ("#um", "#HM"): shown as words, they are noise.
                    if result.isFinal {
                        settled += text
                        onText(LiveText.cleaned(settled), "")
                    } else {
                        onText(LiveText.cleaned(settled), LiveText.cleaned(text))
                    }
                }
            } catch {
                // A preview that stops is not an error worth showing: the recording goes on.
            }
        }

        let kept = ifCurrent(mine) {
            self.analyzer = analyzer
            self.continuation = continuation
            self.results = results
        }
        guard kept else {
            results.cancel()
            return
        }

        try await analyzer.start(inputSequence: stream)
        // Stopped while the analyser was starting: `stop` has already taken it apart.
        let opened = try ifCurrent(mine) {
            try openMicrophone(format: format, backupTo: backupURL, continuation: continuation)
        }
        if !opened {
            continuation.finish()
            await analyzer.cancelAndFinishNow()
        }
    }

    /// The backup file and the tap. Only ever called inside `ifCurrent`, so never after a stop.
    private func openMicrophone(format: AVAudioFormat, backupTo backupURL: URL?,
                                continuation: AsyncStream<AnalyzerInput>.Continuation) throws {
        wanted = true
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { throw Failure.noInput }
        let converter = self.converter
        let backup = self.backup
        if let backupURL { backup.open(backupURL, format: inputFormat) }
        // installTap raises an Objective-C exception, which Swift cannot catch, if a tap is already on the bus
        // or the format given does not match the hardware's; it crashed build 0.1.91 on the owner's iPhone
        // (14 November 2026). So: take off any tap left from before, and let the node use its own format
        // (nil); each buffer says its format and the converter follows it.
        input.removeTap(onBus: 0)
        tapped = false
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
            backup.write(buffer)
            guard let converted = converter.convert(buffer, to: format) else { return }
            continuation.yield(AnalyzerInput(buffer: converted))
        }
        tapped = true
        engine.prepare()
        try engine.start()
    }

    func stop() async {
        // Everything is taken apart before the first wait, so that a later start is not undone by this stop.
        let (analyzer, results) = lock.withLock { () -> (SpeechAnalyzer?, Task<Void, Never>?) in
            generation += 1
            wanted = false
            if tapped {
                engine.inputNode.removeTap(onBus: 0)
                tapped = false
            }
            if engine.isRunning { engine.stop() }
            continuation?.finish()
            continuation = nil
            let taken = (self.analyzer, self.results)
            self.analyzer = nil
            self.results = nil
            return taken
        }
        await analyzer?.cancelAndFinishNow()
        results?.cancel()
    }
}

/// The live engine's own audio, written to a file beside the note while it records. Several notes from the
/// owner's iPhone and iPad (0.1.72, 0.1.120, twice on 0.1.123) were pure digital silence: the recorder wrote
/// zeros while the live preview's engine held the input. The engine's buffers are the sound it did hear, so
/// they are kept, and when the recorder's file turns out silent the note is made from this instead (never
/// lose a recording). Stays open across a pause, so the take resumes in the same file; `finish` closes it.
final class TapBackup: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var format: AVAudioFormat?
    private var loudest: Float = 0
    private var written: Int64 = 0
    /// For buffers in another format than the file's, after the microphone changes during a take.
    private let converter = BufferConverter()
    private(set) var url: URL?

    /// How many frames have been written to this take's file. It grows while the engine is capturing, in a
    /// silent room as well, and stops when the engine or the disk does.
    var frames: Int64 { lock.lock(); defer { lock.unlock() }; return written }
    /// How far into the file that is.
    var secondsWritten: Double {
        lock.lock(); defer { lock.unlock() }
        guard let rate = format?.sampleRate, rate > 0 else { return 0 }
        return Double(written) / rate
    }

    /// The file has been renamed while open: it goes on being written under its new name.
    func moved(to url: URL) {
        lock.lock(); defer { lock.unlock() }
        self.url = url
    }

    /// Opens the file for a new take, or keeps the one already open for this take (after a pause). The file
    /// is made on the first buffer, in that buffer's own format, so it always matches what the engine gives.
    func open(_ url: URL, format: AVAudioFormat) {
        lock.lock(); defer { lock.unlock() }
        // By path: the same file under a URL written differently must not be started again.
        if self.url?.standardizedFileURL.path == url.standardizedFileURL.path { return }
        file = nil
        self.format = nil
        self.url = url
        loudest = 0
        written = 0
    }

    /// Called on the audio thread for each buffer the engine hears.
    func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let url else { return }
        if file == nil {
            let f = buffer.format
            // 16-bit on disk (about 5.7 MB a minute at 48 kHz), the engine's own format in memory.
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM), AVSampleRateKey: f.sampleRate,
                AVNumberOfChannelsKey: f.channelCount, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ]
            file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: f.commonFormat, interleaved: f.isInterleaved)
            format = f
        }
        guard let file, let format, let buffer = converter.convert(buffer, to: format) else { return }
        do {
            try file.write(from: buffer)
            written += Int64(buffer.frameLength)
        } catch {
            // Not counted: a full disk shows as a take that has stopped growing.
        }
        if let channel = buffer.floatChannelData?[0] {
            var peak: Float = 0
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channel[i])) }
            loudest = max(loudest, peak)
        }
    }

    /// The loudest sample heard so far, from 0 to 1 (0.001 is about -60 dB, a very quiet room).
    var peak: Float { lock.lock(); defer { lock.unlock() }; return loudest }

    /// Closes the file; returns where it is and the loudest sample, or nil if nothing was written.
    func finish() -> (url: URL, peak: Float)? {
        lock.lock(); defer { lock.unlock() }
        defer { file = nil; format = nil; url = nil; loudest = 0; written = 0 }
        guard let url, file != nil else { return nil }
        return (url, loudest)
    }

    /// The loudest sample in an audio file, from 0 to 1, read in chunks (for a backup found after a crash).
    static func loudest(in url: URL) throws -> Float {
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { return 0 }
        var loudest: Float = 0
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            guard let channels = buffer.floatChannelData else { continue }
            for c in 0..<Int(buffer.format.channelCount) {
                for i in 0..<Int(buffer.frameLength) { loudest = max(loudest, abs(channels[c][i])) }
            }
        }
        return loudest
    }

    /// Whether a backup found after a crash should become the recording: the recorder wrote silence and
    /// the live engine heard sound (0.001 is about -60 dB, a very quiet room).
    static func shouldRescue(recordingPeak: Float, backupPeak: Float) -> Bool {
        recordingPeak < 0.001 && backupPeak > 0.001
    }

    /// An audio file's length in seconds.
    static func seconds(in url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        return rate > 0 ? Double(file.length) / rate : 0
    }

    /// Whether a backup adds nothing to a recording that has sound: no more than a second longer. A longer
    /// backup may hold a tail the recorder never wrote, and is kept.
    /// Assumes the recorder and the live tap started at the same moment (not checked on a device yet). The
    /// one-second margin is a guess, not a measurement.
    static func isDuplicate(recordingSeconds: Double, backupSeconds: Double) -> Bool {
        backupSeconds <= recordingSeconds + 1
    }

    /// What becomes of the backup when a take stops.
    enum Keep: Equatable {
        /// It adds nothing: the recorder has the sound, or the backup has none. Deleted.
        case discard
        /// The recorder wrote only silence: the backup becomes the note's audio.
        case replace
        /// The recorder lost the microphone for part of the take and the backup covers the take: the backup
        /// becomes the note's audio, and the recorder's own file is kept beside it.
        case replaceKeepingRecording
        /// The recorder lost the microphone for part of the take and the backup is shorter (it started late,
        /// or stopped): the recorder's file stays the note's audio and the backup is kept beside it.
        case keepBeside
        /// The recorder stopped and the take went on from the live audio: the note's audio is the recorder's
        /// file followed by the end of the backup, and both are kept as well.
        case join
    }

    /// Decides what the backup is for once a take has stopped. A dropout part-way through used to be missed,
    /// because only the loudest reading of the whole take was looked at, and the backup was deleted.
    ///
    /// `takeSeconds` is given only when the take went on from the live audio after the recorder stopped: how
    /// long it was, without pauses. The two files are then joined, never one put in the other's place: a
    /// backup's length says nothing about what is in it. A recorder that wrote only zeros is rescued as ever.
    static func keep(recorderLoudest: Double, recorderDroppedOut: Bool, backupPeak: Float,
                     recordingSeconds: Double?, backupSeconds: Double?, takeSeconds: Double? = nil) -> Keep {
        if takeSeconds != nil, !(recorderLoudest < -100 && backupPeak > 0.001) {
            return recordingSeconds == nil ? .keepBeside : .join
        }
        guard backupPeak > 0.001 else { return .discard }
        if recorderLoudest < -100 { return .replace }
        guard recorderDroppedOut else { return .discard }
        if let recording = recordingSeconds, let backup = backupSeconds, backup >= recording - 2 { return .replaceKeepingRecording }
        return .keepBeside
    }

    /// How much of the live audio follows the recorder's file when the two are joined: what that file lacks and
    /// two seconds more, a moment said twice rather than lost. If the recorder had also written silence for part
    /// of the take, all of the live audio, because what was said then is nowhere else.
    static func tailSeconds(take: Double, recording: Double, backup: Double, recorderDroppedOut: Bool) -> Double {
        recorderDroppedOut ? backup : max(0, take - recording) + 2
    }

    /// The backup's name when it is kept beside a note's audio: not `engine-backup.caf`, which the pipeline
    /// treats as left over from a crash and may delete.
    static let keptName = "live-audio.caf"
    /// The recorder's own file, kept when the note's audio was made from the backup after a dropout.
    static let recorderCopyName = "recorder-audio.wav"

    enum ReplaceError: LocalizedError {
        case noBuffer
        var errorDescription: String? { "the live audio could not be read" }
    }

    /// Writes `recording` followed by the last `seconds` of `backup` over `recording`, in the recording's own
    /// rate and channels. Throws, leaving `recording` as it was, if it could not.
    static func join(_ recording: URL, tailOf backup: URL, seconds: Double) throws {
        let first = try AVAudioFile(forReading: recording)
        let second = try AVAudioFile(forReading: backup)
        let format = first.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let temporary = recording.deletingLastPathComponent().appending(path: "audio-joined.wav")
        try? FileManager.default.removeItem(at: temporary)
        // Nothing half-written is left behind; after a join that worked there is nothing here to remove.
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            let out = try AVAudioFile(forWriting: temporary, settings: settings,
                                      commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            guard let head = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384),
                  let tail = AVAudioPCMBuffer(pcmFormat: second.processingFormat, frameCapacity: 16_384)
            else { throw ReplaceError.noBuffer }
            while first.framePosition < first.length {
                try first.read(into: head)
                if head.frameLength == 0 { break }
                try out.write(from: head)
            }
            let wanted = AVAudioFramePosition(max(0, seconds) * second.processingFormat.sampleRate)
            second.framePosition = max(0, second.length - wanted)
            let converter = BufferConverter()
            var added: AVAudioFrameCount = 0
            while second.framePosition < second.length {
                try second.read(into: tail)
                if tail.frameLength == 0 { break }
                guard let converted = converter.convert(tail, to: format) else { continue }
                try out.write(from: converted)
                added += converted.frameLength
            }
            guard added > 0 else { throw ReplaceError.noBuffer }
        }
        _ = try FileManager.default.replaceItemAt(recording, withItemAt: temporary)
    }

    /// Where in the live audio the recorder had stopped, in seconds, written down when the take went on from it.
    static let fromName = "live-audio.from"

    enum Recovery: Equatable {
        /// Nothing for this to do: any leftover backup is the pipeline's to deal with, as ever.
        case nothing
        /// The note's audio is now the recorder's part followed by the live audio's; both originals are kept.
        case joined
        /// Live audio is kept with the note and is not in its audio.
        case keptApart
    }

    /// For a take that was never stopped, because the app died. If it had gone on from the live audio, or the
    /// live audio is longer than the recorder's file, the note is made from both. Deletes no original.
    static func recover(recording: URL) -> Recovery {
        let manager = FileManager.default
        let folder = recording.deletingLastPathComponent()
        let engine = folder.appending(path: "engine-backup.caf")
        let live = folder.appending(path: keptName)
        let original = folder.appending(path: recorderCopyName)
        let onLiveAudio = manager.fileExists(atPath: live.path)
        guard recording.pathExtension.lowercased() == "wav",
              onLiveAudio || manager.fileExists(atPath: engine.path) else { return .nothing }
        // Cut off while joining: what the note's audio holds is not known.
        if manager.fileExists(atPath: original.path) { return .keptApart }
        var backup = onLiveAudio ? live : engine
        guard let recorded = try? seconds(in: recording), let heard = try? seconds(in: backup),
              let recorderPeak = try? loudest(in: recording), let backupPeak = try? loudest(in: backup) else { return .keptApart }
        let rescue = shouldRescue(recordingPeak: recorderPeak, backupPeak: backupPeak)
        let tail: Double
        if onLiveAudio {
            let from = (try? String(contentsOf: folder.appending(path: fromName), encoding: .utf8)).flatMap { Double($0) }
            // Not written down: all of it, so that some is said twice rather than lost.
            tail = from.map { max(0, heard - $0) + 2 } ?? heard
        } else {
            // A silent recorder, a silent backup or one that adds nothing: the pipeline's rescue, unchanged.
            guard !rescue, backupPeak > 0.001, !isDuplicate(recordingSeconds: recorded, backupSeconds: heard) else { return .nothing }
            guard (try? manager.moveItem(at: engine, to: live)) != nil else { return .keptApart }
            backup = live
            tail = heard - recorded + 2
        }
        do {
            try manager.copyItem(at: recording, to: original)
            if rescue {
                try replace(recording, with: backup)
            } else {
                try join(recording, tailOf: backup, seconds: tail)
            }
            return .joined
        } catch {
            // The recording is as it was, so the copy of it adds nothing.
            try? manager.removeItem(at: original)
            return .keptApart
        }
    }

    /// Writes the backup as the note's audio file (16-bit PCM at the backup's own rate, its channels). Throws
    /// if it could not; a target that does not exist yet is made.
    static func replace(_ target: URL, with backup: URL) throws {
        let source = try AVAudioFile(forReading: backup)
        let processing = source.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: processing.sampleRate,
            AVNumberOfChannelsKey: processing.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let temporary = target.deletingLastPathComponent().appending(path: "audio-rescued.wav")
        try? FileManager.default.removeItem(at: temporary)
        do {
            let out = try AVAudioFile(forWriting: temporary, settings: settings,
                                      commonFormat: processing.commonFormat, interleaved: processing.isInterleaved)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: 16_384) else { throw ReplaceError.noBuffer }
            while source.framePosition < source.length {
                try source.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try out.write(from: buffer)
            }
        }
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: target)
        }
    }
}

/// Converts the microphone's buffers to the format the speech model asks for.
final class BufferConverter: @unchecked Sendable {
    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format || converter?.outputFormat != format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter, buffer.format.sampleRate > 0 else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var error: NSError?
        nonisolated(unsafe) var consumed = false
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }
}

/// The live words as they are shown while recording. Apple's live speech model can put a tag where it heard
/// a filler or a sound ("Can you read? #HM me, Claude #um. So"), seen on an iPad on 18 December 2026; the
/// transcript made from the file afterwards has none. A tag is `#` followed by letters: it goes, with the
/// space before it. Only the preview changes; nothing here is saved.
enum LiveText {
    static func cleaned(_ text: String) -> String {
        guard text.contains("#") else { return text }
        var out = ""
        var i = text.startIndex
        while i < text.endIndex {
            let next = text.index(after: i)
            if text[i] == "#", next < text.endIndex, text[next].isLetter {
                var end = next
                while end < text.endIndex, text[end].isLetter { end = text.index(after: end) }
                while out.last == " " { out.removeLast() }
                i = end
                continue
            }
            out.append(text[i])
            i = next
        }
        // A tag at the very start leaves the space that followed it.
        if let first = text.first, first != " " {
            while out.first == " " { out.removeFirst() }
        }
        return out
    }
}
