import AVFoundation
import AVKit
import ImageIO
import SGitVault
import SwiftUI
import UniformTypeIdentifiers

// The start of the file manager: each file in the lab has a page of its own, where it can be watched,
// looked into, renamed, cut in the editor, sent encrypted, saved to Photos or deleted.

/// How far a copy into the lab has got. Written from the copying thread, read by the screen four times a second.
final class LabCopyMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var _done: Int64 = 0
    private var _total: Int64 = 0
    private var _progress: Progress?
    private var _lastValue = -1.0
    private var _lastChange = Date.distantPast
    private var _stalled = false

    func set(done: Int64) { lock.withLock { _done = done } }
    func set(total: Int64) { lock.withLock { _total = total } }
    func watch(_ progress: Progress?, at now: Date = Date()) {
        lock.withLock { _progress = progress; _lastValue = -1; _lastChange = now; _stalled = false }
    }
    func reset() { lock.withLock { _done = 0; _total = 0; _progress = nil; _lastValue = -1; _stalled = false } }

    /// Bytes copied and the size, when known.
    var bytes: (done: Int64, total: Int64) { lock.withLock { (_done, _total) } }

    var fraction: Double? { fraction(at: Date()) }

    /// From 0 to 1, from the bytes when the size is known, else from what Photos reports; nil when neither is known.
    /// Photos often gives a total and then no steps: once its fraction has not moved for 2 s the answer is nil for the
    /// rest of the copy, so the bar never sits at 0% and jumps to 100% (cl-1.design's review, 11 Dec 2026).
    func fraction(at now: Date) -> Double? {
        lock.withLock {
            if _total > 0 { return min(1, Double(_done) / Double(_total)) }
            guard !_stalled, let progress = _progress, progress.totalUnitCount > 0 else { return nil }
            let value = progress.fractionCompleted
            if value != _lastValue {
                _lastValue = value
                _lastChange = now
            } else if now.timeIntervalSince(_lastChange) > 2 {
                _stalled = true
                return nil
            }
            return value
        }
    }
}

enum LabCopy {
    /// Copies `source` to `target` in 8 MiB pieces, telling `progress` the bytes copied so far.
    /// Never holds more than one piece in memory.
    static func copy(_ source: URL, to target: URL, progress: (Int64) -> Void) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        FileManager.default.createFile(atPath: target.path, contents: nil)
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        var done: Int64 = 0
        while true {
            let piece: Data = try autoreleasepool { try input.read(upToCount: 8 << 20) ?? Data() }
            if piece.isEmpty { break }
            try output.write(contentsOf: piece)
            done += Int64(piece.count)
            progress(done)
        }
    }

    /// Copies one file chosen in Files (readable only while its scope is open) into a new temporary folder,
    /// with progress. A folder is taken by the older path, without progress, and gives its first file.
    static func fromFiles(_ url: URL, meter: LabCopyMeter) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return nil }
        if isFolder.boolValue { return PickedFile.keepAll(scoped: url).first?.url }
        meter.set(total: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "incoming", directoryHint: .isDirectory)
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: url.lastPathComponent)
            try copy(url, to: target) { meter.set(done: $0) }
            return target
        } catch {
            return nil
        }
    }
}

/// The copy's progress bar, with bytes, speed and time left when the size is known.
struct LabCopyProgress: View {
    let title: String
    let started: Date
    let meter: LabCopyMeter

    var body: some View {
        let elapsed = Date().timeIntervalSince(started)
        let bytes = meter.bytes
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(LabFormat.duration(elapsed)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let fraction = meter.fraction {
                ProgressView(value: fraction)
                Text(detail(fraction: fraction, done: bytes.done, total: bytes.total, elapsed: elapsed))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func detail(fraction: Double, done: Int64, total: Int64, elapsed: TimeInterval) -> String {
        let percent = "\(Int((fraction * 100).rounded(.down)))%"
        guard total > 0, done > 0, elapsed > 0.5 else { return percent }
        let speed = Double(done) / elapsed
        let left = Double(total - done) / max(speed, 1)
        return "\(percent) · \(LabFormat.bytes(Int(done))) of \(LabFormat.bytes(Int(total))) · "
            + "\(String(format: "%.0f", speed / 1_048_576)) MiB/s · \(LabFormat.duration(left)) left"
    }
}

/// One line of what is known about a file.
struct LabFact: Identifiable, Hashable {
    let name: String
    let value: String
    var id: String { name }
}

enum LabFileFacts {
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "3gp"]
    static let soundExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "caf", "aiff", "aif", "flac"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "gif", "tiff", "tif", "dng", "webp"]

    static func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }
    static func isSound(_ url: URL) -> Bool { soundExtensions.contains(url.pathExtension.lowercased()) }
    static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// What the file is, from its name and the file system: no reading of its content.
    static func basic(_ url: URL) -> [LabFact] {
        var out: [LabFact] = []
        out.append(LabFact(name: "Size", value: LabFormat.bytes(LabFiles.size(url))))
        if let type = UTType(filenameExtension: url.pathExtension), let description = type.localizedDescription {
            out.append(LabFact(name: "Kind", value: description))
        }
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        if let date = values?.creationDate {
            out.append(LabFact(name: "In the lab since", value: date.formatted(date: .abbreviated, time: .shortened)))
        }
        return out
    }

    /// What the file holds: length, picture size, codec, frame rate, data rate, sound, recording date.
    static func media(_ url: URL) async -> [LabFact] {
        var out: [LabFact] = []
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
            out.append(LabFact(name: "Length", value: clock(duration.seconds)))
            let bitsPerSecond = Double(LabFiles.size(url)) * 8 / duration.seconds
            out.append(LabFact(name: "Data rate (whole file)", value: rate(bitsPerSecond)))
        }
        let tracks = (try? await asset.load(.tracks)) ?? []
        for track in tracks where track.mediaType == .video {
            if let size = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
                let shown = size.applying(transform)
                let width = Int(abs(shown.width)), height = Int(abs(shown.height))
                out.append(LabFact(name: "Picture", value: "\(width) × \(height) (\(resolutionLabel(width: width, height: height))\(height > width ? ", portrait" : ""))"))
            }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 {
                out.append(LabFact(name: "Frame rate", value: fpsText(fps)))
            }
            if let formats = try? await track.load(.formatDescriptions), let first = formats.first {
                out.append(LabFact(name: "Video codec", value: codecName(CMFormatDescriptionGetMediaSubType(first))))
            }
            if let characteristics = try? await track.load(.mediaCharacteristics), characteristics.contains(.containsHDRVideo) {
                out.append(LabFact(name: "HDR", value: "Yes"))
            }
            if let estimated = try? await track.load(.estimatedDataRate), estimated > 0 {
                out.append(LabFact(name: "Video data rate", value: rate(Double(estimated))))
            }
            break
        }
        for track in tracks where track.mediaType == .audio {
            if let formats = try? await track.load(.formatDescriptions), let first = formats.first {
                var text = codecName(CMFormatDescriptionGetMediaSubType(first))
                if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee {
                    let channels = Int(basic.mChannelsPerFrame)
                    text += ", \(String(format: "%.1f", basic.mSampleRate / 1000)) kHz, "
                        + (channels == 1 ? "mono" : channels == 2 ? "stereo" : "\(channels) channels")
                }
                out.append(LabFact(name: "Sound", value: text))
            }
            break
        }
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) {
            out.append(LabFact(name: "Recorded", value: date.formatted(date: .abbreviated, time: .shortened)))
        }
        return out
    }

    /// An image's pixel size and the camera that took it, read from its header only.
    static func image(_ url: URL) -> [LabFact] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [] }
        var out: [LabFact] = []
        if let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int {
            out.append(LabFact(name: "Picture", value: "\(width) × \(height)"))
        }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any], let model = tiff[kCGImagePropertyTIFFModel] as? String {
            out.append(LabFact(name: "Camera", value: model))
        }
        return out
    }

    /// "4K", "1080p", "720p": the shorter side names the picture.
    static func resolutionLabel(width: Int, height: Int) -> String {
        let short = min(width, height)
        switch short {
        case 2160...: return "4K"
        case 1440..<2160: return "1440p"
        default: return "\(short)p"
        }
    }

    /// "60 fps", "29.97 fps".
    static func fpsText(_ fps: Float) -> String {
        abs(fps - fps.rounded()) < 0.05 ? String(format: "%.0f fps", fps.rounded()) : String(format: "%.2f fps", fps)
    }

    /// What a row says under the name, and the length for the badge: "224.9 MB · 1080p · 30 fps", "0:45".
    static func summary(_ url: URL) async -> (meta: String, badge: String?) {
        var items = [LabFormat.bytes(LabFiles.size(url))]
        var badge: String?
        if isVideo(url) || isSound(url) {
            let asset = AVURLAsset(url: url)
            if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
                badge = clock(duration.seconds)
            }
            if let track = try? await asset.loadTracks(withMediaType: .video).first {
                if let size = try? await track.load(.naturalSize) {
                    items.append(resolutionLabel(width: Int(abs(size.width)), height: Int(abs(size.height))))
                }
                if let fps = try? await track.load(.nominalFrameRate), fps > 0 { items.append(fpsText(fps)) }
            }
        } else if isImage(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int {
            items.append("\(width) × \(height)")
        }
        return (items.joined(separator: " · "), badge)
    }

    static func clock(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole % 3600 / 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }

    static func rate(_ bitsPerSecond: Double) -> String {
        bitsPerSecond >= 1_000_000 ? String(format: "%.1f Mbit/s", bitsPerSecond / 1_000_000)
            : String(format: "%.0f kbit/s", bitsPerSecond / 1000)
    }

    static func codecName(_ code: FourCharCode) -> String {
        let text = fourCC(code)
        let names: [String: String] = [
            "avc1": "H.264", "hvc1": "HEVC (H.265)", "hev1": "HEVC (H.265)", "apcn": "ProRes 422", "apch": "ProRes 422 HQ",
            "apcs": "ProRes 422 LT", "ap4h": "ProRes 4444", "jpeg": "Motion JPEG", "mp4v": "MPEG-4",
            "aac ": "AAC", "lpcm": "PCM", "alac": "Apple Lossless", ".mp3": "MP3", "opus": "Opus", "flac": "FLAC",
        ]
        return names[text] ?? text.trimmingCharacters(in: .whitespaces)
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [UInt8(code >> 24 & 0xFF), UInt8(code >> 16 & 0xFF), UInt8(code >> 8 & 0xFF), UInt8(code & 0xFF)]
        return String(bytes: bytes, encoding: .ascii) ?? String(code)
    }

    /// A small picture of the file: a frame of a video, a reduced image, or nil.
    static func thumbnail(_ url: URL, side: CGFloat) async -> UIImage? {
        if isVideo(url) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: side, height: side)
            guard let frame = try? await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image else { return nil }
            return UIImage(cgImage: frame)
        }
        if isImage(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: side]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }
        return nil
    }
}

extension LabFiles {
    struct NameTaken: LocalizedError {
        var errorDescription: String? { "A file with that name is already in the lab." }
    }

    struct NameEmpty: LocalizedError {
        var errorDescription: String? { "A name cannot be empty." }
    }

    /// The name cleaned of what a file name cannot hold; the old extension is kept when the new name has none.
    static func cleanName(_ typed: String, keeping old: URL) -> String {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        let oldExtension = old.pathExtension
        if !name.isEmpty, !oldExtension.isEmpty, (name as NSString).pathExtension.isEmpty { name += ".\(oldExtension)" }
        return name
    }

    /// Renames a lab file in place and gives its new address.
    static func rename(_ url: URL, to typed: String) throws -> URL {
        let name = cleanName(typed, keeping: url)
        guard !name.isEmpty else { throw NameEmpty() }
        if name == url.lastPathComponent { return url }
        let target = url.deletingLastPathComponent().appending(path: name)
        guard !FileManager.default.fileExists(atPath: target.path) else { throw NameTaken() }
        try FileManager.default.moveItem(at: url, to: target)
        moveRecord(from: url, to: target)
        return target
    }

    /// Why this file cannot be renamed or deleted now, or nil: an upload of it is running or waiting to resume.
    @MainActor static func busyReason(_ url: URL) -> String? {
        let run = LabUploadRun.shared
        if run.running && run.fileName == url.lastPathComponent { return "This file is being sent now. Stop the upload in POC 2 first." }
        if LabJournal.all().contains(where: { $0.canResume && $0.filePath == url.path }) {
            return "A paused upload of this file can still resume. Resuming needs the file as it is, so finish or drop that upload in POC 4 first."
        }
        return nil
    }
}

/// What the lab knows about a file from when it came in: its SHA-256, where it came from, and when.
/// Kept beside the files (`lab/meta/<name>.json`), so a file's page shows them at once.
struct LabFileRecord: Codable, Equatable {
    var sha256: String?
    var source: String?
    var added: Date
}

extension LabFiles {
    static var recordFolder: URL { folder.deletingLastPathComponent().appending(path: "meta", directoryHint: .isDirectory) }

    static func recordURL(_ url: URL) -> URL { recordFolder.appending(path: url.lastPathComponent + ".json") }

    static func record(for url: URL) -> LabFileRecord? {
        guard let data = try? Data(contentsOf: recordURL(url)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LabFileRecord.self, from: data)
    }

    static func save(_ record: LabFileRecord, for url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(record) else { return }
        try? FileManager.default.createDirectory(at: recordFolder, withIntermediateDirectories: true)
        try? data.write(to: recordURL(url), options: .atomic)
    }

    static func moveRecord(from old: URL, to new: URL) {
        guard FileManager.default.fileExists(atPath: recordURL(old).path) else { return }
        try? FileManager.default.removeItem(at: recordURL(new))
        try? FileManager.default.moveItem(at: recordURL(old), to: recordURL(new))
    }

    /// Deletes a lab file and what is known about it.
    static func delete(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: recordURL(url))
    }
}

/// Thumbnails and row lines, made once per file version (path and modification date), not on every scroll.
@MainActor
enum LabRowCache {
    static var thumbnails: [String: UIImage] = [:]
    static var summaries: [String: (meta: String, badge: String?)] = [:]

    static func key(_ url: URL) -> String {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return "\(url.path)|\(date.timeIntervalSince1970)"
    }

    static func remember(_ image: UIImage?, _ summary: (meta: String, badge: String?), for key: String) {
        if thumbnails.count > 300 { thumbnails.removeAll() }
        if summaries.count > 1000 { summaries.removeAll() }
        if let image { thumbnails[key] = image }
        summaries[key] = summary
    }
}

/// A file's row: a 56 pt thumbnail with the length on it, the name (cut in the middle), and a line of what it is.
struct LabFileRow: View {
    let url: URL
    @State private var thumbnail: UIImage?
    @State private var meta: String?
    @State private var badge: String?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15))
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        .padding(3)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(meta ?? LabFormat.bytes(LabFiles.size(url)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(badge.map { "length \($0)" } ?? "")
        .task(id: LabRowCache.key(url)) { await load() }
    }

    private func load() async {
        let key = LabRowCache.key(url)
        if let summary = LabRowCache.summaries[key] {
            thumbnail = LabRowCache.thumbnails[key]
            meta = summary.meta
            badge = summary.badge
            return
        }
        let image = await LabFileFacts.thumbnail(url, side: 168)
        let summary = await LabFileFacts.summary(url)
        LabRowCache.remember(image, summary, for: key)
        thumbnail = image
        meta = summary.meta
        badge = summary.badge
    }

    private var symbol: String {
        if LabFileFacts.isVideo(url) { return "film" }
        if LabFileFacts.isSound(url) { return "waveform" }
        if LabFileFacts.isImage(url) { return "photo" }
        return "doc"
    }
}

/// A file's own page (cl-1.design's spec, Site__Agent__Design site/factory/dinis-cruz/cl-1/design/jobs/sgit-files-home/,
/// sections 3.3 and 4): the preview, Send encrypted as the main action, Trim and Transcript beside it, what the file
/// is in sections, its SHA-256, and Delete last. Rename, Share and Save to Photos are under More.
struct LabFileView: View {
    let shelf: VaultShelf?
    let people: PeopleModel?
    @State private var url: URL
    @State private var mediaFacts: [LabFact] = []
    @State private var record: LabFileRecord?
    @State private var hashing = false
    @State private var player: AVPlayer?
    @State private var aspect: CGFloat?
    @State private var picture: UIImage?
    @State private var preview: URL?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var problem: String?
    @State private var saved: String?
    @State private var showSend = false
    @State private var sentFile: URL?
    @State private var showSent = false
    @State private var run = LabUploadRun.shared
    @State private var goCut = false
    @State private var links: [LabTransferRecord] = []
    @State private var linkToStop: LabTransferRecord?
    @State private var goTranscript = false
    @Environment(\.dismiss) private var dismiss

    init(url: URL, shelf: VaultShelf?, people: PeopleModel?) {
        _url = State(initialValue: url)
        self.shelf = shelf
        self.people = people
    }

    private var isVideo: Bool { LabFileFacts.isVideo(url) }
    /// True while an upload started from this page runs, or has just ended.
    private var sending: Bool { sentFile != nil && run.phase != .idle && run.fileName == sentFile?.lastPathComponent }
    private var canTranscribe: Bool { people != nil && (isVideo || LabFileFacts.isSound(url)) }

    var body: some View {
        List {
            Section {
                look
                mainActions
            }
            if sending { Section("Sending") { LabTransferDashboard(run: run) } }
            if !links.isEmpty {
                Section("Sent and received") {
                    ForEach(links) { link in
                        NavigationLink {
                            if link.way == .sent {
                                LabLinkPage(record: link, shelf: shelf, people: people)
                            } else {
                                LabTransferDetail(record: link)
                            }
                        } label: {
                            LabLinkRow(record: link, onFilePage: true)
                        }
                        .swipeActions(edge: .trailing) {
                            if link.way == .sent, LabLinkState.of(link).working, LabLinkControl.canStop(link.transferId), shelf?.token != nil {
                                Button(role: .destructive) { linkToStop = link } label: { Label("Stop", systemImage: "xmark.octagon") }
                            }
                        }
                    }
                }
            }
            if !mediaFacts.isEmpty {
                Section(isVideo ? "Video" : LabFileFacts.isSound(url) ? "Sound" : "Picture") {
                    ForEach(mediaFacts) { LabValue(name: $0.name, value: $0.value) }
                }
            }
            Section("File") {
                ForEach(LabFileFacts.basic(url)) { LabValue(name: $0.name, value: $0.value) }
                if let source = record?.source { LabValue(name: "Came from", value: source) }
            }
            Section("Integrity") { integrity }
            if let problem { Section { notice(problem, "exclamationmark.triangle.fill", LabPartLook.critical) } }
            if let saved { Section { notice(saved, "checkmark.circle.fill", LabPartLook.good) } }
            Section {
                Button(role: .destructive) { askDelete() } label: { Label("Delete from this phone", systemImage: "trash") }
            }
        }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { startRename() } label: { Label("Rename", systemImage: "pencil") }
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                    if isVideo || LabFileFacts.isImage(url) {
                        Button { Task { await saveToPhotos() } } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
                    }
                    Divider()
                    Button(role: .destructive) { askDelete() } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("More")
                }
            }
        }
        .sheet(isPresented: $showSend) {
            if let shelf { LabSendSheet(url: url, shelf: shelf) { sentFile = $0 } }
        }
        .sheet(isPresented: $showSent) { LabSentSheet(shelf: shelf) }
        .onChange(of: run.phase) { _, phase in
            if phase == .done, sentFile != nil, run.fileName == sentFile?.lastPathComponent { showSent = true }
        }
        .navigationDestination(isPresented: $goCut) { LabMediaView(initial: url) }
        .navigationDestination(isPresented: $goTranscript) {
            if let people { LabTranscriptView(people: people, initial: url) }
        }
        .quickLookPreview($preview)
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName).textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        } message: {
            Text("Leave the extension off to keep .\(url.pathExtension).")
        }
        .confirmationDialog("Delete \(url.lastPathComponent)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if !stoppableLinks.isEmpty, shelf?.token != nil {
                Button("Delete and stop its links", role: .destructive) { Task { await deleteAndStop() } }
                Button("Delete from this phone only", role: .destructive) { delete() }
            } else {
                Button("Delete from this phone", role: .destructive) { delete() }
            }
        } message: {
            Text(stoppableLinks.isEmpty ? LabFileView.deleteWords
                 : "It is removed from this phone. \(stoppableLinks.count == 1 ? "Its link still works" : "\(stoppableLinks.count) of its links still work"): stop \(stoppableLinks.count == 1 ? "it" : "them") as well, or leave \(stoppableLinks.count == 1 ? "it" : "them") working until \(stoppableLinks.count == 1 ? "it ends" : "they end").")
        }
        .task(id: url) { await load() }
        .onAppear { reloadLinks() }
        .onChange(of: run.phase) { _, _ in reloadLinks() }
        .onChange(of: Int(run.fraction * 20)) { _, _ in reloadLinks() }
        .confirmationDialog("Stop this link?", isPresented: Binding(get: { linkToStop != nil }, set: { if !$0 { linkToStop = nil } }),
                            titleVisibility: .visible) {
            Button("Stop the link", role: .destructive) {
                if let link = linkToStop, let token = shelf?.token {
                    Task {
                        do { try await LabLinkActions.stop(link, token: token) } catch { problem = error.localizedDescription }
                        reloadLinks()
                    }
                }
            }
        } message: {
            Text("Anyone who has it will no longer be able to open the file. This cannot be undone.")
        }
        .onDisappear { player?.pause() }
    }

    static let deleteWords = "It is removed from this phone. Copies in Photos or Files stay, and copies already sent stay on the server until their links expire."

    @ViewBuilder private var look: some View {
        if let player {
            VideoPlayer(player: player)
                .aspectRatio(aspect ?? 16 / 9, contentMode: .fit)
                .frame(maxHeight: 460)
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets())
        } else if let picture {
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 360)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Picture: \(url.deletingPathExtension().lastPathComponent)")
        } else if LabFileFacts.isSound(url) {
            Label("Sound: open it to listen", systemImage: "waveform")
        } else {
            Label("No preview here: open it to see it", systemImage: "doc")
        }
        Button { preview = url } label: {
            Label("Open full screen", systemImage: "arrow.up.left.and.arrow.down.right")
        }
    }

    @ViewBuilder private var mainActions: some View {
        if shelf != nil {
            Button { showSend = true } label: {
                Label("Send encrypted", systemImage: "lock.shield.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        if isVideo || canTranscribe {
            HStack(spacing: 10) {
                if isVideo {
                    Button { goCut = true } label: {
                        Label("Trim or smaller", systemImage: "scissors").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                if canTranscribe {
                    Button { goTranscript = true } label: {
                        Label("Transcript", systemImage: "text.bubble").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder private var integrity: some View {
        if let hash = record?.sha256 {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("SHA-256")
                    Spacer()
                    Button("Copy") {
                        UIPasteboard.general.string = hash
                        saved = "SHA-256 copied"
                    }
                    .buttonStyle(.borderless)
                }
                Text(hash).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                Text(record?.source == nil ? "Worked out on this phone" : "Checked when it came in")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            Button {
                Task { await workOutHash() }
            } label: {
                Label(hashing ? "Working out the SHA-256…" : "Work out the SHA-256", systemImage: "number")
            }
            .disabled(hashing)
        }
    }

    private func notice(_ text: String, _ symbol: String, _ colour: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(colour)
        }
    }

    /// This file's transfers, matched by name (a smaller copy has its own name and its own page).
    private func reloadLinks() {
        let mine = LabFiles.record(for: url)?.sha256
        links = LabTransferRecord.all().filter { $0.belongs(to: url, sha256: mine) }
    }

    /// This file's links that still work and can be stopped from here.
    private var stoppableLinks: [LabTransferRecord] {
        links.filter { $0.way == .sent && LabLinkState.of($0).working && LabLinkControl.canStop($0.transferId) }
    }

    private func load() async {
        record = LabFiles.record(for: url)
        mediaFacts = []
        if isVideo || LabFileFacts.isSound(url) {
            mediaFacts = await LabFileFacts.media(url)
            if isVideo {
                let asset = AVURLAsset(url: url)
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let size = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
                    let shown = size.applying(transform)
                    if abs(shown.height) > 0 { aspect = abs(shown.width) / abs(shown.height) }
                }
                player = AVPlayer(url: url)
            }
        } else if LabFileFacts.isImage(url) {
            mediaFacts = LabFileFacts.image(url)
            picture = await LabFileFacts.thumbnail(url, side: 1200)
        }
    }

    private func workOutHash() async {
        hashing = true
        let target = url
        let hash = await Task.detached { try? VaultFileCipher.sha256(of: target) }.value
        hashing = false
        guard let hash else {
            problem = "Could not read the file to work out its SHA-256."
            return
        }
        var updated = record ?? LabFileRecord(sha256: nil, source: nil, added: Date())
        updated.sha256 = hash
        LabFiles.save(updated, for: url)
        record = updated
    }

    private func startRename() {
        problem = nil
        if let reason = LabFiles.busyReason(url) { problem = reason; return }
        newName = url.deletingPathExtension().lastPathComponent
        renaming = true
    }

    private func rename() {
        do {
            player?.pause()
            let renamed = try LabFiles.rename(url, to: newName)
            player = nil
            url = renamed
            saved = "Renamed to \(renamed.lastPathComponent)"
        } catch {
            problem = error.localizedDescription
        }
    }

    private func askDelete() {
        problem = nil
        if let reason = LabFiles.busyReason(url) { problem = reason; return }
        confirmDelete = true
    }

    private func deleteAndStop() async {
        guard let token = shelf?.token else { return }
        for link in stoppableLinks {
            do { try await LabLinkActions.stop(link, token: token) } catch {
                problem = error.localizedDescription
                reloadLinks()
                return
            }
        }
        delete()
    }

    private func delete() {
        player?.pause()
        player = nil
        do {
            try LabFiles.delete(url)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func saveToPhotos() async {
        problem = nil
        do {
            try await PhotoLibrary.save(url, isVideo: isVideo)
            saved = "Saved to Photos"
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Choosing a lab file: the same rows as POC 1, with a thumbnail and the size, the chosen one ticked.
struct LabFileChooser: View {
    @Binding var chosen: URL?
    @State private var files: [URL] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if files.isEmpty {
                Text("No files yet. Bring one in with POC 1.").foregroundStyle(.secondary)
            }
            ForEach(files, id: \.self) { url in
                Button {
                    chosen = url
                    dismiss()
                } label: {
                    HStack {
                        LabFileRow(url: url)
                        Spacer()
                        if url == chosen {
                            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Chosen")
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Choose a file")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { files = LabFiles.all() }
    }
}
