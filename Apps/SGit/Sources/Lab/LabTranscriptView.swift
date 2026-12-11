import AVFoundation
import CoreMedia
import Speech
import SwiftUI

/// POC 3: what keeps an upload going when the phone locks, and what iOS answered for the last one.
struct LabLockView: View {
    let shelf: VaultShelf
    @Bindable private var run = LabUploadRun.shared

    var body: some View {
        List {
            Section {
                Toggle("Keep going when the phone locks", isOn: $run.continueWhenLocked)
            } footer: {
                Text("When you press Send in POC 2 (or Resume in POC 4), the app asks iOS for a continued-processing task. iOS then shows the upload on the Lock Screen and in the Dynamic Island with its progress, and lets it go on in the background. You can cancel it there: the upload pauses and keeps what it sent. Closing the app from the app switcher still stops it.")
            }
            Section("The last upload") {
                LabValue(name: "iOS answered", value: run.continuedStatus ?? "Not asked yet")
                LabValue(name: "State", value: run.phase.rawValue)
                if run.phase != .idle { LabProgressBanner(run: run) }
            }
            Section {
                NavigationLink { LabSendView(shelf: shelf) } label: { Label("Send a file (POC 2)", systemImage: "arrow.up.circle") }
            } footer: {
                Text("To try it: start a large send, lock the phone, and watch the Lock Screen. The log in POC 2 says when the app went to the background, what iOS allowed, and when it came back.")
            }
        }
        .navigationTitle("POC 3")
    }
}

/// POC 6: the sound of a lab file transcribed on the phone with Apple's speech model, kept as a lab file and
/// sendable to an agent: often all an agent needs, at a tiny fraction of the video's size.
struct LabTranscriptView: View {
    let people: PeopleModel
    /// The file to start on, when opened from a file's page.
    var initial: URL?
    @State private var chosen: URL?
    @State private var locales: [String] = []
    @State private var locale = ""
    @State private var working = false
    @State private var status = ""
    @State private var transcript = ""
    @State private var lines = 0
    @State private var log: [LabEvent] = []
    @State private var clock = Date()
    @State private var sendTo: String?
    @State private var sent: String?

    private var media: [URL] {
        LabFiles.all().filter { ["mov", "mp4", "m4v", "3gp", "m4a", "mp3", "wav", "aac", "caf"].contains($0.pathExtension.lowercased()) }
    }
    private var contacts: [SGitContactChoice] {
        (people.hub?.contacts ?? []).filter { $0.card.inbox != nil }.map { SGitContactChoice(id: $0.id, name: $0.name) }
    }

    var body: some View {
        List {
            Section {
                Picker("File", selection: $chosen) {
                    Text("Choose").tag(URL?.none)
                    ForEach(media, id: \.self) { url in
                        Text("\(url.lastPathComponent) (\(LabFormat.bytes(LabFiles.size(url))))").tag(URL?.some(url))
                    }
                }
                if !locales.isEmpty {
                    Picker("Language", selection: $locale) {
                        ForEach(locales, id: \.self) { Text($0).tag($0) }
                    }
                }
                Button { Task { await transcribe() } } label: { Label("Transcribe on this phone", systemImage: "text.quote") }
                    .disabled(chosen == nil || working || locale.isEmpty)
                if working { ProgressView { Text(status).font(.caption) } }
            } footer: {
                Text("Apple's speech model, on this phone. A video's sound is taken out first (as in POC 5). Nothing leaves the phone here.")
            }
            if !transcript.isEmpty {
                Section("Transcript, \(lines) lines, \(LabFormat.bytes(transcript.utf8.count))") {
                    Text(transcript).font(.callout).textSelection(.enabled)
                    ShareLink(item: transcript) { Label("Share the transcript", systemImage: "square.and.arrow.up") }
                }
                if !contacts.isEmpty {
                    Section("Send it to an agent") {
                        Picker("To", selection: $sendTo) {
                            Text("Choose").tag(String?.none)
                            ForEach(contacts) { item in Text(item.name).tag(Optional(item.id)) }
                        }
                        Button("Send the transcript, sealed to their key") { Task { await send() } }
                            .disabled(sendTo == nil)
                        if let sent { Text(sent).font(.callout) }
                    }
                }
            }
            if !log.isEmpty {
                Section("Log, newest first") { LabLogList(events: Array(log.reversed())) }
            }
        }
        .navigationTitle("POC 6")
        .onAppear { if chosen == nil, let initial { chosen = initial } }
        .task {
            locales = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
            let preferred = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)?.identifier(.bcp47)
            locale = preferred ?? locales.first ?? ""
            if chosen == nil { chosen = media.first }
            if !SpeechTranscriber.isAvailable { note(1, "speech", "Apple's speech model is not available on this phone") }
        }
    }

    private func note(_ level: Int, _ stage: String, _ text: String) {
        log.append(LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text))
    }

    private func transcribe() async {
        guard let source = chosen else { return }
        working = true
        defer { working = false }
        transcript = ""
        sent = nil
        let began = Date()
        do {
            var audio = source
            var cleanup: URL?
            if ["mov", "mp4", "m4v", "3gp"].contains(source.pathExtension.lowercased()) {
                status = "Taking the sound out of the video"
                let asset = AVURLAsset(url: source)
                guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                    note(1, "speech", "This phone cannot take the sound out of this video")
                    return
                }
                let target = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
                try await session.export(to: target, as: .m4a)
                audio = target
                cleanup = target
                note(2, "speech", "Sound taken out: \(LabFormat.bytes(LabFiles.size(target))) in \(LabFormat.duration(Date().timeIntervalSince(began)))")
            }
            defer { if let cleanup { try? FileManager.default.removeItem(at: cleanup) } }
            guard let speechLocale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: locale)) else {
                note(1, "speech", "\(locale) is not supported on this phone")
                return
            }
            let transcriber = SpeechTranscriber(locale: speechLocale, preset: .transcription)
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                status = "Downloading Apple's speech model for \(locale)"
                note(2, "speech", status)
                try await request.downloadAndInstall()
            }
            status = "Transcribing"
            let started = Date()
            let file = try AVAudioFile(forReading: audio)
            let seconds = Double(file.length) / max(file.processingFormat.sampleRate, 1)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let collector = Task { () throws -> [String] in
                var out: [String] = []
                for try await result in transcriber.results {
                    guard result.isFinal else { continue }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { continue }
                    let at = CMTimeGetSeconds(result.range.start)
                    let stamp = at.isFinite ? String(format: "[%d:%02d] ", Int(at) / 60, Int(at) % 60) : ""
                    out.append(stamp + text)
                }
                return out
            }
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let found = try await collector.value
            lines = found.count
            transcript = found.joined(separator: "\n")
            let took = Date().timeIntervalSince(started)
            note(1, "speech", "\(found.count) lines from \(LabFormat.duration(seconds)) of sound in \(LabFormat.duration(took)) (\(String(format: "%.1f", seconds / max(took, 0.01)))× real time); \(LabFormat.bytes(transcript.utf8.count)) of text from a \(LabFormat.bytes(LabFiles.size(source))) file")
            let name = source.deletingPathExtension().lastPathComponent + " transcript.txt"
            let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: name)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(transcript.utf8).write(to: target)
            let kept = try LabFiles.adopt(target)
            note(2, "speech", "Kept as \(kept.lastPathComponent) in the lab")
        } catch {
            note(1, "speech", "Transcription failed: \(error.localizedDescription)")
        }
    }

    private func send() async {
        guard let hub = people.hub, let id = sendTo, let contact = hub.contacts.first(where: { $0.id == id }) else { return }
        do {
            try await hub.sendText("Transcript of \(chosen?.lastPathComponent ?? "a file") (\(locale), on the phone):\n\n" + transcript, to: contact)
            sent = "Sent to \(contact.name) (\(LabFormat.bytes(transcript.utf8.count)))."
        } catch {
            sent = "Not sent: \(error.localizedDescription)"
        }
    }
}

struct SGitContactChoice: Identifiable, Hashable {
    let id: String
    let name: String
}
