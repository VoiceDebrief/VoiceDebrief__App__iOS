import AVFoundation
import AVKit
import SwiftUI

/// POC 5: see a video, choose the part to send (or split it into pieces), and make it smaller, on the phone, before
/// anything is encrypted or sent. Each result is a new lab file, which POC 2 sends.
struct LabMediaView: View {
    /// The video to start on, when opened from a file's page.
    var initial: URL?
    enum Quality: String, CaseIterable, Identifiable {
        case original, hevc1080, p720, p540, p480, sound
        var id: String { rawValue }
        var title: String {
            switch self {
            case .original: "Original quality (no re-encoding, fast)"
            case .hevc1080: "1080p HEVC"
            case .p720: "720p"
            case .p540: "540p"
            case .p480: "480p"
            case .sound: "Sound only (M4A)"
            }
        }
        var short: String {
            switch self {
            case .original: "orig"
            case .hevc1080: "1080p"
            case .p720: "720p"
            case .p540: "540p"
            case .p480: "480p"
            case .sound: "sound"
            }
        }
        var preset: String {
            switch self {
            case .original: AVAssetExportPresetPassthrough
            case .hevc1080: AVAssetExportPresetHEVC1920x1080
            case .p720: AVAssetExportPreset1280x720
            case .p540: AVAssetExportPreset960x540
            case .p480: AVAssetExportPreset640x480
            case .sound: AVAssetExportPresetAppleM4A
            }
        }
        var fileType: AVFileType { self == .sound ? .m4a : .mov }
        var fileExtension: String { self == .sound ? "m4a" : "mov" }
    }

    @State private var chosen: URL?
    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    @State private var start: Double = 0
    @State private var end: Double = 0
    @State private var quality = Quality.original
    @State private var pieces = 4
    @State private var thumbnails: [UIImage] = []
    @State private var working = false
    @State private var progress = 0.0
    @State private var step = ""
    @State private var log: [LabEvent] = []
    @State private var clock = Date()

    private var videos: [URL] {
        LabFiles.all().filter { ["mov", "mp4", "m4v", "3gp"].contains($0.pathExtension.lowercased()) }
    }

    var body: some View {
        List {
            Section {
                Picker("Video", selection: $chosen) {
                    Text("Choose").tag(URL?.none)
                    ForEach(videos, id: \.self) { url in
                        Text("\(url.lastPathComponent) (\(LabFormat.bytes(LabFiles.size(url))))").tag(URL?.some(url))
                    }
                }
            } footer: {
                Text("Videos brought in with POC 1. Cutting with original quality copies the chosen part without re-encoding it.")
            }
            if let player, duration > 0 {
                Section("Watch") {
                    VideoPlayer(player: player)
                        .frame(height: 220)
                        .listRowInsets(EdgeInsets())
                    if !thumbnails.isEmpty {
                        HStack(spacing: 2) {
                            ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
                                Image(uiImage: image).resizable().scaledToFill().frame(height: 36).frame(maxWidth: .infinity).clipped()
                            }
                        }
                    }
                }
                Section {
                    LabValue(name: "Length", value: hms(duration))
                    VStack(alignment: .leading) {
                        Text("Start \(hms(start))").font(.callout.monospacedDigit())
                        Slider(value: $start, in: 0...duration, onEditingChanged: { editing in if !editing { seek(start) } })
                            .onChange(of: start) { _, value in if value > end - 1 { end = min(duration, value + 1) } }
                    }
                    VStack(alignment: .leading) {
                        Text("End \(hms(end))").font(.callout.monospacedDigit())
                        Slider(value: $end, in: 0...duration, onEditingChanged: { editing in if !editing { seek(end) } })
                            .onChange(of: end) { _, value in if value < start + 1 { start = max(0, value - 1) } }
                    }
                    LabValue(name: "Selected", value: "\(hms(end - start)) of \(hms(duration))")
                    Button("Select all") { start = 0; end = duration }
                } header: {
                    Text("The part to keep")
                }
                Section {
                    Picker("Quality", selection: $quality) {
                        ForEach(Quality.allCases) { item in Text(item.title).tag(item) }
                    }
                    Button { Task { await export(ranges: [(start, end)]) } } label: {
                        Label("Make a file of the selected part", systemImage: "scissors")
                    }
                    .disabled(working)
                    Button { Task { await splitSoundAndPicture() } } label: {
                        Label("Split sound and picture (two files)", systemImage: "waveform.and.photo")
                    }
                    .disabled(working)
                    Stepper("Cut the selected part into \(pieces) pieces", value: $pieces, in: 2...12)
                    Button { Task { await export(ranges: split()) } } label: {
                        Label("Cut into \(pieces) files of \(hms((end - start) / Double(pieces))) each", systemImage: "square.split.2x1")
                    }
                    .disabled(working)
                    if working {
                        ProgressView(value: progress) { Text(step).font(.caption) }
                    }
                } header: {
                    Text("Make it")
                } footer: {
                    Text("Split sound and picture makes the sound as M4A and the picture without sound at the quality chosen above. Each result is a new file in the lab, sent with POC 2. Nothing leaves the phone here.")
                }
            }
            if !log.isEmpty {
                Section("Log, newest first") { LabLogList(events: Array(log.reversed())) }
            }
        }
        .navigationTitle("POC 5")
        .onChange(of: chosen) { _, url in Task { await open(url) } }
        .onAppear { if chosen == nil { chosen = initial ?? videos.first } }
        .onDisappear { player?.pause() }
    }

    private func note(_ level: Int, _ stage: String, _ text: String) {
        log.append(LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text))
    }

    private func hms(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole % 3600 / 60, whole % 60)
                             : String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func seek(_ seconds: Double) {
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func open(_ url: URL?) async {
        player?.pause()
        player = nil
        thumbnails = []
        duration = 0
        guard let url else { return }
        let asset = AVURLAsset(url: url)
        do {
            let length = try await asset.load(.duration).seconds
            guard length.isFinite, length > 0 else { note(1, "open", "Not a video this phone can read"); return }
            duration = length
            start = 0
            end = length
            player = AVPlayer(url: url)
            var size = CGSize.zero
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                size = try await track.load(.naturalSize)
            }
            note(2, "open", "\(url.lastPathComponent): \(hms(length)), \(Int(size.width))×\(Int(size.height)), \(LabFormat.bytes(LabFiles.size(url)))")
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 160)
            var made: [UIImage] = []
            for index in 0..<8 {
                let time = CMTime(seconds: length * (Double(index) + 0.5) / 8, preferredTimescale: 600)
                if let image = try? await generator.image(at: time).image { made.append(UIImage(cgImage: image)) }
            }
            thumbnails = made
        } catch {
            note(1, "open", "Could not open it: \(error.localizedDescription)")
        }
    }

    private func splitSoundAndPicture() async {
        guard let source = chosen else { return }
        working = true
        defer { working = false }
        let asset = AVURLAsset(url: source)
        let base = source.deletingPathExtension().lastPathComponent
        let span = "\(hms(start).replacingOccurrences(of: ":", with: "."))-\(hms(end).replacingOccurrences(of: ":", with: "."))"
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
        // The sound: Apple's M4A preset over the chosen part of the original.
        step = "The sound"
        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) {
            session.timeRange = range
            await run(session, name: "\(base) \(span) sound.m4a", as: .m4a, original: source)
        } else {
            note(1, "split", "This phone cannot take the sound out of this video")
        }
        // The picture: a composition holding only the video track of the chosen part.
        step = "The picture, without sound"
        do {
            guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
                note(1, "split", "There is no picture in this file")
                return
            }
            let composition = AVMutableComposition()
            guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return }
            try track.insertTimeRange(range, of: videoTrack, at: .zero)
            track.preferredTransform = try await videoTrack.load(.preferredTransform)
            let preset = quality == .sound ? AVAssetExportPresetPassthrough : quality.preset
            guard let session = AVAssetExportSession(asset: composition, presetName: preset) else {
                note(1, "split", "This phone cannot make \(quality.title) of the picture")
                return
            }
            let label = quality == .sound ? "orig" : quality.short
            await run(session, name: "\(base) \(span) picture \(label).mov", as: .mov, original: source)
        } catch {
            note(1, "split", "The picture failed: \(error.localizedDescription)")
        }
        progress = 1
        step = "Done"
    }

    /// One export with its progress, its result kept in the lab and its size against the original's.
    private func run(_ session: AVAssetExportSession, name: String, as fileType: AVFileType, original: URL) async {
        progress = 0
        let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: name)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let before = LabFiles.size(original)
        let began = Date()
        let watcher = Task {
            for await state in session.states(updateInterval: 0.5) {
                if case .exporting(let made) = state { progress = made.fractionCompleted }
            }
        }
        do {
            try await session.export(to: target, as: fileType)
            watcher.cancel()
            let kept = try LabFiles.adopt(target)
            let after = LabFiles.size(kept)
            let share = before > 0 ? Double(after) / Double(before) * 100 : 0
            note(1, "export", "\(kept.lastPathComponent): \(LabFormat.bytes(after)) (\(String(format: "%.1f", share))% of the original's \(LabFormat.bytes(before))) in \(LabFormat.duration(Date().timeIntervalSince(began)))")
        } catch {
            watcher.cancel()
            note(1, "export", "\(name) failed: \(error.localizedDescription)")
        }
    }

    private func split() -> [(Double, Double)] {
        let size = (end - start) / Double(pieces)
        return (0..<pieces).map { index in (start + Double(index) * size, index == pieces - 1 ? end : start + Double(index + 1) * size) }
    }

    private func export(ranges: [(Double, Double)]) async {
        guard let source = chosen else { return }
        working = true
        defer { working = false }
        let asset = AVURLAsset(url: source)
        let base = source.deletingPathExtension().lastPathComponent
        let before = LabFiles.size(source)
        for (index, range) in ranges.enumerated() {
            progress = 0
            step = ranges.count > 1 ? "Piece \(index + 1) of \(ranges.count)" : "Making the file"
            guard let session = AVAssetExportSession(asset: asset, presetName: quality.preset) else {
                note(1, "export", "This phone cannot make \(quality.title) from this video")
                return
            }
            session.timeRange = CMTimeRange(start: CMTime(seconds: range.0, preferredTimescale: 600),
                                            end: CMTime(seconds: range.1, preferredTimescale: 600))
            let name = "\(base) \(hms(range.0).replacingOccurrences(of: ":", with: "."))-\(hms(range.1).replacingOccurrences(of: ":", with: ".")) \(quality.short).\(quality.fileExtension)"
            let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: name)
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let began = Date()
            let watcher = Task {
                for await state in session.states(updateInterval: 0.5) {
                    if case .exporting(let made) = state { progress = made.fractionCompleted }
                }
            }
            do {
                try await session.export(to: target, as: quality.fileType)
                watcher.cancel()
                let kept = try LabFiles.adopt(target)
                let after = LabFiles.size(kept)
                let seconds = Date().timeIntervalSince(began)
                let share = before > 0 ? Double(after) / Double(before) * 100 : 0
                note(1, "export", "\(kept.lastPathComponent): \(LabFormat.bytes(after)) (\(String(format: "%.1f", share))% of the original's \(LabFormat.bytes(before))) in \(LabFormat.duration(seconds))")
            } catch {
                watcher.cancel()
                note(1, "export", "\(name) failed: \(error.localizedDescription)")
                return
            }
        }
        progress = 1
        step = "Done"
    }
}
