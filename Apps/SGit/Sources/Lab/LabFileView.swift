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

    func set(done: Int64) { lock.withLock { _done = done } }
    func set(total: Int64) { lock.withLock { _total = total } }
    func watch(_ progress: Progress?) { lock.withLock { _progress = progress } }
    func reset() { lock.withLock { _done = 0; _total = 0; _progress = nil } }

    /// Bytes copied and the size, when known.
    var bytes: (done: Int64, total: Int64) { lock.withLock { (_done, _total) } }

    /// From 0 to 1, from the bytes when the size is known, else from what Photos reports; nil when neither is known.
    var fraction: Double? {
        lock.withLock {
            if _total > 0 { return min(1, Double(_done) / Double(_total)) }
            if let progress = _progress, progress.totalUnitCount > 0 { return progress.fractionCompleted }
            return nil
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
                Text("Photos does not say how far it has got for this file").font(.caption).foregroundStyle(.secondary)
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
                out.append(LabFact(name: "Picture", value: "\(width) × \(height)\(height > width ? " (portrait)" : "")"))
            }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 {
                out.append(LabFact(name: "Frame rate", value: String(format: "%.2f fps", fps)))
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

/// A file's row in the list: a thumbnail, the name, and its size.
struct LabFileRow: View {
    let url: URL
    @State private var thumbnail: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15))
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(2)
                Text(LabFormat.bytes(LabFiles.size(url))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .task(id: url) { thumbnail = await LabFileFacts.thumbnail(url, side: 144) }
    }

    private var symbol: String {
        if LabFileFacts.isVideo(url) { return "film" }
        if LabFileFacts.isSound(url) { return "waveform" }
        if LabFileFacts.isImage(url) { return "photo" }
        return "doc"
    }
}

/// A file's own page: watch it, see what it is, and act on it.
struct LabFileView: View {
    let shelf: VaultShelf?
    let people: PeopleModel?
    @State private var url: URL
    @State private var facts: [LabFact] = []
    @State private var mediaFacts: [LabFact] = []
    @State private var hash: String?
    @State private var hashing = false
    @State private var player: AVPlayer?
    @State private var picture: UIImage?
    @State private var preview: URL?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var problem: String?
    @State private var saved: String?
    @Environment(\.dismiss) private var dismiss

    init(url: URL, shelf: VaultShelf?, people: PeopleModel?) {
        _url = State(initialValue: url)
        self.shelf = shelf
        self.people = people
    }

    var body: some View {
        List {
            Section { look }
            Section("About this file") {
                ForEach(facts) { LabValue(name: $0.name, value: $0.value) }
                ForEach(mediaFacts) { LabValue(name: $0.name, value: $0.value) }
                if let hash {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SHA-256")
                        Text(hash).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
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
            Section("Do") { actions }
            if let problem {
                Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            if let saved {
                Section { Label(saved, systemImage: "checkmark.circle").foregroundStyle(.green) }
            }
        }
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { startRename() } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) { askDelete() } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("More")
                }
            }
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
            Button("Delete from the lab", role: .destructive) { delete() }
        } message: {
            Text("It is removed from this phone's lab. Copies in Photos, Files or already sent stay where they are.")
        }
        .task(id: url) { await load() }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder private var look: some View {
        if let player {
            VideoPlayer(player: player)
                .frame(height: 260)
                .listRowInsets(EdgeInsets())
        } else if let picture {
            Image(uiImage: picture)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 320)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("The picture")
        } else if LabFileFacts.isSound(url) {
            Label("Sound file: open it to listen", systemImage: "waveform")
        } else {
            Label("No preview here: open it to see it", systemImage: "doc")
        }
        Button { preview = url } label: {
            Label("Open full screen", systemImage: "arrow.up.left.and.arrow.down.right")
        }
    }

    @ViewBuilder private var actions: some View {
        if LabFileFacts.isVideo(url) {
            NavigationLink { LabMediaView(initial: url) } label: {
                Label("Cut, split or make smaller", systemImage: "scissors")
            }
        }
        if let people, LabFileFacts.isVideo(url) || LabFileFacts.isSound(url) {
            NavigationLink { LabTranscriptView(people: people, initial: url) } label: {
                Label("Transcript on the phone", systemImage: "text.bubble")
            }
        }
        if let shelf {
            NavigationLink { LabSendView(shelf: shelf, initial: url) } label: {
                Label("Send encrypted", systemImage: "lock.shield")
            }
        }
        if LabFileFacts.isVideo(url) || LabFileFacts.isImage(url) {
            Button {
                Task { await saveToPhotos() }
            } label: {
                Label("Save to Photos", systemImage: "square.and.arrow.down")
            }
        }
        Button { startRename() } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) { askDelete() } label: { Label("Delete", systemImage: "trash") }
    }

    private func load() async {
        facts = LabFileFacts.basic(url)
        hash = nil
        if LabFileFacts.isVideo(url) || LabFileFacts.isSound(url) {
            mediaFacts = await LabFileFacts.media(url)
            if LabFileFacts.isVideo(url) { player = AVPlayer(url: url) }
        } else if LabFileFacts.isImage(url) {
            mediaFacts = LabFileFacts.image(url)
            picture = await LabFileFacts.thumbnail(url, side: 1200)
        }
    }

    private func workOutHash() async {
        hashing = true
        let target = url
        hash = await Task.detached { (try? VaultFileCipher.sha256(of: target)) ?? "could not read the file" }.value
        hashing = false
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

    private func delete() {
        player?.pause()
        player = nil
        do {
            try FileManager.default.removeItem(at: url)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func saveToPhotos() async {
        problem = nil
        do {
            try await PhotoLibrary.save(url, isVideo: LabFileFacts.isVideo(url))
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
