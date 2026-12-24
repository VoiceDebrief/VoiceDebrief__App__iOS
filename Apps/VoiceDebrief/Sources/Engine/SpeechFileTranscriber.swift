import AVFoundation
import CoreMedia
import Foundation
import Speech

enum TranscribeError: LocalizedError {
    case unavailable
    case unsupportedLocale(String)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Apple's speech model is not available on this device."
        case .unsupportedLocale(let id):
            return "Apple's speech model does not support \(id) on this device."
        case .unreadable(let name):
            return "This audio could not be read (\(name)). .m4a, .mp3, .wav and WhatsApp's Ogg Opus (.opus, .ogg) work."
        }
    }
}

/// Which speech locale to use, from the person's preferred languages in order (pure, so it is tested).
enum LocalePick {
    static func normal(_ id: String) -> String { id.replacingOccurrences(of: "_", with: "-").lowercased() }
    static func language(_ id: String) -> String { String(normal(id).split(separator: "-").first ?? "") }

    /// For each preferred language in order: the same locale if it is supported; else, for the same
    /// language, the device's own region if supported, an installed locale, then the first supported one
    /// alphabetically (en-PT with nothing installed gives en-AU: a guess, which the menu can change).
    /// Nil if no preferred language is supported.
    static func pick(preferred: [String], supported: [String], installed: [String], region: String? = nil) -> String? {
        for wanted in preferred {
            if let exact = supported.first(where: { normal($0) == normal(wanted) }) { return exact }
            let lang = language(wanted)
            let same = supported.filter { language($0) == lang }
            if let region, let local = same.first(where: { normal($0) == normal(lang + "-" + region) }) { return local }
            if let mine = same.first(where: { id in installed.contains { normal($0) == normal(id) } }) { return mine }
            if let any = same.first { return any }
        }
        return nil
    }

    /// A locale chosen automatically by the old rule, to be replaced once: it is what the old rule picks
    /// (`oldPick`, so a choice made by hand is left alone), it has the language of a preferred one but
    /// another region, and the preferred one itself is supported (en-ZA for en-GB).
    static func replacement(for current: String, oldPick: String?, preferred: [String], supported: [String]) -> String? {
        guard let oldPick, normal(oldPick) == normal(current),
              let wanted = preferred.first(where: { language($0) == language(current) }),
              normal(wanted) != normal(current),
              let exact = supported.first(where: { normal($0) == normal(wanted) }) else { return nil }
        return exact
    }
}

/// A recorded or imported audio file to a transcript, with Apple's SpeechAnalyzer, on the device.
enum SpeechFileTranscriber {
    static var isAvailable: Bool { SpeechTranscriber.isAvailable }

    /// What the screens go by. A sample launch is shown as a device that can: the simulator the pictures are
    /// taken on has no speech model.
    static var canTranscribe: Bool { LaunchOptions.sampleSet() != nil || isAvailable }

    /// Every locale the speech model can transcribe, as BCP 47 identifiers, sorted.
    static func supportedLocaleIds() async -> [String] {
        await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
    }

    /// The locales whose model is already on the device.
    static func installedLocaleIds() async -> [String] {
        await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }.sorted()
    }

    /// The supported locale for the person's first preferred language that has one, if there is one.
    /// Follows Settings' language order, not the region: a device with en-GB first and installed was seen
    /// transcribing in en-ZA, most likely because `supportedLocale(equivalentTo: Locale.current)` matched a
    /// language and region with no variant of its own (such as `en_PT`) to another English.
    static func defaultLocaleId() async -> String? {
        let supported = await supportedLocaleIds()
        let installed = await installedLocaleIds()
        if let picked = LocalePick.pick(preferred: Locale.preferredLanguages, supported: supported, installed: installed,
                                        region: Locale.current.region?.identifier) {
            return picked
        }
        return await regionLocaleId()
    }

    /// What the app picked before: the supported locale "equivalent" to the device's language and region.
    static func regionLocaleId() async -> String? {
        await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)?.identifier(.bcp47)
    }

    static func transcribe(url: URL, localeId: String,
                           onStatus: @escaping @Sendable (String) -> Void) async throws -> Transcript {
        guard SpeechTranscriber.isAvailable else { throw TranscribeError.unavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeId)) else {
            throw TranscribeError.unsupportedLocale(localeId)
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)

        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onStatus("Downloading Apple's speech model for \(localeId)")
            try await request.downloadAndInstall()
        }

        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw TranscribeError.unreadable(url.lastPathComponent)
        }

        onStatus("Transcribing")
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task { () throws -> [TranscriptLine] in
            var lines: [TranscriptLine] = []
            for try await result in transcriber.results {
                guard result.isFinal else { continue }
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                lines.append(TranscriptLine(startMs: milliseconds(result.range.start),
                                            endMs: milliseconds(result.range.end),
                                            text: text))
            }
            return lines
        }

        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            collector.cancel()
            throw error
        }
        let lines = try await collector.value
        return Transcript(localeId: locale.identifier(.bcp47), lines: lines)
    }

    /// The length of an audio file in seconds, if it can be read.
    static func audioSeconds(url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        guard rate > 0 else { return nil }
        return Double(file.length) / rate
    }

    static func milliseconds(_ time: CMTime) -> Int {
        let seconds = CMTimeGetSeconds(time)
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int((seconds * 1000).rounded())
    }
}
