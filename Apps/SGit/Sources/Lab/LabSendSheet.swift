import AVFoundation
import CryptoKit
import ImageIO
import SGitVault
import SwiftUI
import UniformTypeIdentifiers

// The send sheet and the Sent sheet, from cl-1.design's spec (Site__Agent__Design site/factory/dinis-cruz/cl-1/design/
// jobs/sgit-send-sheet/, 11 Dec 2026), which came from the client panel's first pass (AgileCell__App__SGit-iOS
// research/2026-12-11__panel-first-pass-synthesis.md): say what will happen, then one button.

/// This phone's last finished upload speed on each kind of network, so a time is never invented.
enum LabSpeedMemory {
    static func key(onMobile: Bool) -> String { onMobile ? "lab.speed.mobile" : "lab.speed.wifi" }

    /// Keeps the average of a finished upload; ones under 5 MB say little about the network and are left out.
    static func remember(mbps: Double, bytes: Int, onMobile: Bool) {
        guard mbps.isFinite, mbps > 0, bytes >= 5_000_000 else { return }
        UserDefaults.standard.set(mbps, forKey: key(onMobile: onMobile))
    }

    static func mbps(onMobile: Bool) -> Double? {
        let value = UserDefaults.standard.double(forKey: key(onMobile: onMobile))
        return value > 0 ? value : nil
    }

    /// Seconds to send `bytes` at `mbps`.
    static func seconds(bytes: Int64, mbps: Double) -> TimeInterval { Double(bytes) * 8 / (mbps * 1_000_000) }

    /// "about 25 minutes", "about 2 hours 10 minutes", "under a minute".
    static func words(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "under a minute" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "about \(minutes) minute\(minutes == 1 ? "" : "s")" }
        let hours = minutes / 60, rest = minutes % 60
        return "about \(hours) hour\(hours == 1 ? "" : "s")\(rest > 0 ? " \(rest) min" : "")"
    }
}

/// The copies the sheet can offer for a video.
enum LabCopyKind: String, CaseIterable, Identifiable {
    case original, p1080, p720, sound
    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: "Original"
        case .p1080: "1080p"
        case .p720: "720p"
        case .sound: "Sound"
        }
    }

    var preset: String? {
        switch self {
        case .original: nil
        case .p1080: AVAssetExportPresetHEVC1920x1080
        case .p720: AVAssetExportPreset1280x720
        case .sound: AVAssetExportPresetAppleM4A
        }
    }

    var fileType: AVFileType { self == .sound ? .m4a : .mov }
    var fileExtension: String { self == .sound ? "m4a" : "mov" }
}

enum LabSmallerCopy {
    /// The export's own estimate of the copy's size, or nil when it cannot say.
    static func estimate(_ url: URL, _ kind: LabCopyKind) async -> Int64? {
        guard let preset = kind.preset,
              let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: preset) else { return nil }
        session.outputFileType = kind.fileType
        let bytes = try? await session.estimatedOutputFileLengthInBytes
        return bytes.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Makes the copy as a new lab file, without location and other identifying metadata (`forSharing`).
    /// Runs under a background task so it can finish if the phone locks for a short while.
    static func make(_ url: URL, _ kind: LabCopyKind, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        guard let preset = kind.preset,
              let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: preset) else {
            throw LabCopyFailed()
        }
        session.metadataItemFilter = AVMetadataItemFilter.forSharing()
        let base = url.deletingPathExtension().lastPathComponent
        let temporary = FileManager.default.temporaryDirectory
            .appending(path: "copies-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let target = temporary.appending(path: "\(base) \(kind.title).\(kind.fileExtension)")
        let background = await UIApplication.shared.beginBackgroundTask(withName: "Making a smaller copy")
        defer { Task { @MainActor in UIApplication.shared.endBackgroundTask(background) } }
        let watcher = Task {
            for await state in session.states(updateInterval: 0.25) {
                if case .exporting(let exporting) = state { progress(exporting.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        try await session.export(to: target, as: kind.fileType)
        try Task.checkCancellation()
        return try LabFiles.adopt(target)
    }

    struct LabCopyFailed: LocalizedError {
        var errorDescription: String? { "This phone could not make that copy." }
    }
}

enum LabStrip {
    /// A copy of an image without location, camera and date details (GPS, TIFF, Exif, maker notes, IPTC), the
    /// picture itself and its orientation unchanged. Written to a temporary folder under the same name.
    static func image(_ url: URL) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source) else {
            throw LabSmallerCopy.LabCopyFailed()
        }
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "stripped-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: url.lastPathComponent)
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, type, 1, nil) else {
            throw LabSmallerCopy.LabCopyFailed()
        }
        // Only the orientation is carried over, so the picture still stands the right way up. The image data is copied
        // as it is (CGImageDestinationCopyImageSource): nothing is decoded or compressed again.
        let metadata = CGImageMetadataCreateMutable()
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = properties[kCGImagePropertyOrientation] {
            CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation,
                                                         orientation as CFTypeRef)
        }
        let options: [CFString: Any] = [kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: false,
                                        kCGImageMetadataShouldExcludeGPS: true, kCGImageMetadataShouldExcludeXMP: true]
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) else {
            throw LabSmallerCopy.LabCopyFailed()
        }
        return target
    }

    /// True when the image still carries a location.
    static func hasLocation(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return properties[kCGImagePropertyGPSDictionary] != nil
    }
}

/// The sheet behind "Send encrypted": what will happen, the choices that matter, then one button.
struct LabSendSheet: View {
    let url: URL
    let shelf: VaultShelf
    /// Called once the upload has started, with the file actually sent (the original, a copy or a stripped image).
    var started: (URL) -> Void = { _ in }
    @Bindable private var run = LabUploadRun.shared
    @State private var network = LabNetworkWatch.shared
    @State private var kind = LabCopyKind.original
    @State private var estimates: [LabCopyKind: Int64] = [:]
    @State private var length: Double?
    @State private var thumbnail: UIImage?
    @State private var waitForWifi = LabNetworkPolicy.current == .wifiOnly
    @State private var strip = true
    @State private var working: String?
    @State private var copyFraction: Double?
    @State private var sendTask: Task<Void, Never>?
    @State private var problem: String?
    @AppStorage("lab.server") private var serverText = "https://dev.send.sgraph.ai"
    @Environment(\.dismiss) private var dismiss

    private var isVideo: Bool { LabFileFacts.isVideo(url) }
    private var isImage: Bool { LabFileFacts.isImage(url) }
    private var onMobile: Bool { network.now.onMobile }
    private var originalBytes: Int64 { Int64(LabFiles.size(url)) }

    private func bytes(_ kind: LabCopyKind) -> Int64? { kind == .original ? originalBytes : estimates[kind] }
    private var chosenBytes: Int64 { bytes(kind) ?? originalBytes }

    private func seconds(_ bytes: Int64) -> TimeInterval? {
        LabSpeedMemory.mbps(onMobile: onMobile).map { LabSpeedMemory.seconds(bytes: bytes, mbps: $0) }
    }

    /// A smaller copy is offered for videos when it would take over 10 minutes, on mobile data, or over 500 MB.
    private var offersCopy: Bool {
        guard isVideo else { return false }
        return onMobile || originalBytes > 500_000_000 || (seconds(originalBytes) ?? 0) > 600
    }

    var body: some View {
        NavigationStack {
            List {
                Section { header }
                Section("What will happen") { whatHappens }
                if offersCopy { Section("Send a smaller copy?") { copyChoice } }
                if onMobile {
                    Section {
                        Picker("On mobile data", selection: $waitForWifi) {
                            Text("Send now").tag(false)
                            Text("Wait for Wi-Fi").tag(true)
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("On mobile data")
                    }
                }
                Section("The link") { linkChoice }
                if isVideo || isImage { Section("Privacy") { privacy } }
                Section { advanced }
                if let problem {
                    Section {
                        Label { Text(problem) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LabPartLook.critical)
                        }
                    }
                }
            }
            .navigationTitle("Send")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if working != nil {
                            sendTask?.cancel()
                            working = nil
                            copyFraction = nil
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { button }
            .task { await load() }
            .onAppear { if !run.running { run.sendLabel = "" } }
        }
        .presentationDetents(offersCopy ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(working != nil)
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15))
                if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFill() }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text([LabFormat.bytes(Int(originalBytes)), length.map(LabFileFacts.clock)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var whatHappens: some View {
        if onMobile {
            line("antenna.radiowaves.left.and.right", "On mobile data: uses about \(LabFormat.bytes(Int(chosenBytes)))"
                 + (seconds(chosenBytes).map { ", \(LabSpeedMemory.words($0))" } ?? ""))
        } else if let time = seconds(chosenBytes) {
            line("wifi", "On Wi-Fi: \(LabSpeedMemory.words(time))")
        } else {
            line("wifi", "Time depends on your connection")
        }
        if run.continueWhenLocked {
            line("lock", "You can lock the phone: it keeps sending")
        } else {
            line("lock.open", "Keep the app open while it sends")
        }
        if let time = seconds(chosenBytes), time > 45 * 60 {
            Label {
                Text("If it stops for more than an hour, it starts again. Stay on Wi-Fi and plugged in.")
            } icon: {
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(LabPartLook.warning)
            }
        }
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        Label { Text(text).monospacedDigit() } icon: { Image(systemName: symbol).foregroundStyle(.secondary) }
    }

    /// The original, and the copies that would be at most 80% of its size (a copy that saves little is not offered).
    private var copyOptions: [LabCopyKind] {
        LabCopyKind.allCases.filter { option in
            option == .original || (bytes(option).map { Double($0) <= Double(originalBytes) * 0.8 } ?? false)
        }
    }

    @ViewBuilder private var copyChoice: some View {
        Picker("Copy", selection: $kind) {
            ForEach(copyOptions) { option in
                HStack {
                    Text(option.title)
                    Spacer()
                    Text(choiceWords(option)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                .tag(option)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        if kind != .original {
            Text("The copy is made on this phone, then sent. Keep the app open while the copy is made.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func choiceWords(_ option: LabCopyKind) -> String {
        guard let size = bytes(option) else { return "working it out" }
        let prefix = option == .original ? "" : "about "
        let time = seconds(size).map { ", \(LabSpeedMemory.words($0))" } ?? ""
        return "\(prefix)\(LabFormat.bytes(Int(size)))\(time)"
    }

    @ViewBuilder private var linkChoice: some View {
        TextField("For (optional): a name or a job", text: $run.sendLabel)
            .textInputAutocapitalization(.sentences)
        VStack(alignment: .leading, spacing: 6) {
            Picker("Works for", selection: $run.linkDays) {
                Text("1 day").tag(1)
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
            .pickerStyle(.segmented)
            Text("Works until \(Date().addingTimeInterval(TimeInterval(run.linkDays) * 86400).formatted(.dateTime.weekday(.wide).day().month(.wide)))")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Picker("Downloads", selection: $run.linkDownloads) {
            Text("Unlimited").tag(0)
            Text("1").tag(1)
            Text("5").tag(5)
            Text("10").tag(10)
        }
    }

    @ViewBuilder private var privacy: some View {
        if isImage {
            Toggle("Remove location and camera details", isOn: $strip)
        } else if kind == .original {
            LabValue(name: "Location and camera details", value: "Kept")
            Text("The original is sent exactly as it is. A smaller copy leaves them out.")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            LabValue(name: "Location and camera details", value: "Left out of the copy")
        }
        Text("The Lock Screen says \"Sending a file\", never the file's name.").font(.footnote).foregroundStyle(.secondary)
    }

    private var advanced: some View {
        DisclosureGroup("Advanced") {
            TextField("Server", text: $serverText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
            Picker("Part size", selection: $run.partMiB) {
                Text("5 MiB").tag(5)
                Text("10 MiB").tag(10)
            }
            Stepper("Parts in flight: \(run.workers)", value: $run.workers, in: 1...16)
            Toggle("Keep the screen on while sending", isOn: $run.keepAwake)
        }
    }

    @ViewBuilder private var button: some View {
        VStack(spacing: 6) {
            if shelf.token == nil {
                Text("Add your access key in Settings to send.").font(.callout).frame(maxWidth: .infinity)
            } else if let working {
                if let copyFraction {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: copyFraction)
                        Text("\(working) \(Int(copyFraction * 100))%").font(.callout.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                } else {
                    ProgressView { Text(working) }.frame(maxWidth: .infinity, minHeight: 50)
                }
            } else {
                Button { sendTask = Task { await send() } } label: {
                    Text(buttonWords).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .disabled(run.running)
            }
            Text(run.running ? "Another file is being sent. Wait for it to finish." : "Encrypted on this phone. The server never sees the file.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var buttonWords: String {
        let size = LabFormat.bytes(Int(chosenBytes))
        if onMobile && waitForWifi { return "Send on Wi-Fi · \(size)" }
        if kind != .original { return "Send smaller copy · \(size)" }
        return "Send \(size)"
    }

    private func load() async {
        thumbnail = await LabFileFacts.thumbnail(url, side: 132)
        if isVideo || LabFileFacts.isSound(url) {
            if let duration = try? await AVURLAsset(url: url).load(.duration), duration.seconds.isFinite { length = duration.seconds }
        }
        guard isVideo else { return }
        for option in LabCopyKind.allCases where option != .original {
            if let size = await LabSmallerCopy.estimate(url, option) { estimates[option] = size }
        }
    }

    private func send() async {
        problem = nil
        guard let server = URL(string: serverText), let token = shelf.token else { return }
        var file = url
        do {
            if isVideo && kind != .original {
                working = "Making a smaller copy"
                copyFraction = 0
                file = try await LabSmallerCopy.make(url, kind) { value in Task { @MainActor in copyFraction = value } }
                copyFraction = nil
            } else if isImage && strip {
                working = "Removing location and camera details…"
                file = try LabStrip.image(url)
            }
        } catch is CancellationError {
            working = nil
            copyFraction = nil
            return
        } catch {
            working = nil
            copyFraction = nil
            problem = Task.isCancelled ? nil : error.localizedDescription
            return
        }
        guard !Task.isCancelled else { return }
        working = nil
        let original = LabFiles.record(for: url)?.sha256
        if file == url {
            run.sendFileSHA256 = original
            run.sendSourceSHA256 = nil
            run.sendCopyLabel = nil
        } else {
            run.sendFileSHA256 = nil
            run.sendSourceSHA256 = original
            run.sendCopyLabel = isImage ? "Without location" : "\(kind.title) copy"
            if isVideo {
                LabFiles.save(LabFileRecord(sha256: nil, source: "Smaller copy (\(kind.title)) of \(url.lastPathComponent)", added: Date()), for: file)
            }
        }
        let policy: LabNetworkPolicy? = onMobile ? (waitForWifi ? .wifiOnly : (LabNetworkPolicy.current == .wifiOnly ? .any : nil)) : nil
        run.start(file: file, server: server, token: token, policy: policy)
        started(file)
        dismiss()
    }
}

/// After a send has finished: the link to copy or share, its QR code, and how long it works.
struct LabSentSheet: View {
    var shelf: VaultShelf?
    @Bindable private var run = LabUploadRun.shared
    @State private var showQR = false
    @State private var copied = false
    @State private var downloads: Int?
    @State private var stopped = false
    @State private var confirmStop = false
    @State private var stopping = false
    @State private var problem: String?
    @AppStorage("lab.server") private var serverText = "https://dev.send.sgraph.ai"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sent").font(.headline)
                            Text("\(run.fileName) · \(LabFormat.bytes(run.fileBytes))").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(LabPartLook.good)
                    }
                }
                if stopped {
                    Section {
                        Label {
                            Text("Stopped by you. Nobody can open the link now.")
                        } icon: {
                            Image(systemName: "xmark.octagon.fill").foregroundStyle(LabPartLook.critical)
                        }
                    }
                } else if let link = run.link {
                    Section("The link") {
                        Text(link).font(.caption.monospaced()).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                        HStack {
                            Button {
                                Clipboard.copySecret(link)
                                copied = true
                            } label: {
                                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            ShareLink(item: LabSentSheet.message(link, fileName: run.fileName, ends: run.linkEnds)) {
                                Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        DisclosureGroup("Show QR code", isExpanded: $showQR) {
                            if let image = QRCode.image(link) {
                                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                                    .frame(maxWidth: 240).frame(maxWidth: .infinity)
                                    .accessibilityLabel("QR code of the link")
                            }
                        }
                        Text("Anyone with this link can open the file.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Section {
                        LabValue(name: "Works until", value: run.linkEnds?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "–")
                        LabValue(name: "Downloads", value: downloadWords)
                    }
                    Section {
                        if let id = run.transferId, LabLinkControl.canStop(id) {
                            Button(role: .destructive) { confirmStop = true } label: {
                                Label(stopping ? "Stopping…" : "Stop the link now", systemImage: "xmark.octagon")
                            }
                            .disabled(stopping || shelf?.token == nil)
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Stop the link now", systemImage: "xmark.octagon").foregroundStyle(.secondary)
                                Text("Not for this link: it was sent before links could be stopped").font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if let problem {
                            Label { Text(problem) } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LabPartLook.critical)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Sent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Stop this link now?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop the link", role: .destructive) { Task { await stop() } }
            } message: {
                Text("Nobody will be able to open it again. This cannot be undone. Anyone who already downloaded the file keeps their copy.")
            }
            .task { await refresh() }
        }
        .presentationDetents([.medium, .large])
    }

    /// The words that go with a shared link (the family client's second pass); the person can change them before sending.
    static func message(_ link: String, fileName: String = "", ends: Date? = nil) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let kind = LabFileFacts.videoExtensions.contains(ext) ? "a video"
            : LabFileFacts.imageExtensions.contains(ext) ? "a photo"
            : LabFileFacts.soundExtensions.contains(ext) ? "a recording" : "a file"
        var text = "I've sent you \(kind) with SGit. Tap to open it:\n\(link)\nOnly people with this link can open it."
        if let ends { text += " It works until \(ends.formatted(.dateTime.weekday(.wide).day().month(.wide)))." }
        return text
    }

    private var downloadWords: String {
        let limit = run.linkDownloads == 0 ? "unlimited" : "up to \(run.linkDownloads)"
        guard let counted = downloads else { return run.linkDownloads == 0 ? "Unlimited" : "Up to \(run.linkDownloads)" }
        let downloads = max(0, counted - run.ownDownloads)
        return "\(downloads) so far, \(limit)"
    }

    private func refresh() async {
        guard let id = run.transferId, let server = URL(string: serverText) else { return }
        downloads = (try? await LabLinkControl.info(id, server: server))?.download_count
    }

    private func stop() async {
        guard let id = run.transferId, let server = URL(string: serverText), let token = shelf?.token else { return }
        stopping = true
        problem = nil
        do {
            try await LabLinkControl.stop(id, server: server, token: token)
            stopped = true
        } catch {
            problem = error.localizedDescription
        }
        stopping = false
    }
}

/// A file to open the send sheet for, as a sheet item.
struct LabSendTarget: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Ending a link and reading how it is used, with routes the server already has (checked 11 Dec 2026 on
/// dev.send.sgraph.ai): a transfer created with `delete_auth_hash` (SHA-256, hex, of a secret) is deleted by
/// DELETE /api/transfers/delete/{id} with the secret in `x-sgraph-transfer-delete-auth`, after which its downloads
/// answer 404; GET /api/transfers/info/{id} gives the download count, the limit and the expiry, with no key.
enum LabLinkControl {
    /// 32 random bytes, written base64url: the secret that ends this transfer, kept in the Keychain only.
    static func newStopSecret() -> String {
        Data(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func hash(_ secret: String) -> String { SHA256.hash(data: Data(secret.utf8)).map { String(format: "%02x", $0) }.joined() }

    static func keep(_ secret: String, for transferId: String) {
        LabKeychain.save("stop.\(transferId)", key: SymmetricKey(data: Data(secret.utf8)))
    }

    static func secret(for transferId: String) -> String? {
        LabKeychain.load("stop.\(transferId)").map { key in key.withUnsafeBytes { String(decoding: Data($0), as: UTF8.self) } }
    }

    /// True when this phone can end the link (it was sent from here after 11 Dec 2026).
    static func canStop(_ transferId: String) -> Bool { secret(for: transferId) != nil }

    struct Info: Decodable, Sendable {
        let status: String
        let download_count: Int?
        let max_downloads: Int?
        let expires_at: Double?
        let is_expired: Bool?
    }

    /// The server's view of a link. A 404 means the transfer is no longer there (deleted elsewhere or purged), which is
    /// an answer ("gone"), not a failure; only a network error or another status throws.
    static func info(_ transferId: String, server: URL) async throws -> Info {
        let url = server.appending(path: "api/transfers/info/\(transferId)")
        let (data, response) = try await URLSession.shared.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 404 { return Info(status: "gone", download_count: nil, max_downloads: nil, expires_at: nil, is_expired: true) }
        guard status == 200 else { throw Failed(what: "read the link's state") }
        return try JSONDecoder().decode(Info.self, from: data)
    }

    /// Ends the link on the server: nobody can download the file after this.
    static func stop(_ transferId: String, server: URL, token: String) async throws {
        guard let secret = secret(for: transferId) else { throw Failed(what: "stop this link: it was not sent with a way to stop it") }
        var request = URLRequest(url: server.appending(path: "api/transfers/delete/\(transferId)"))
        request.httpMethod = "DELETE"
        request.setValue(token, forHTTPHeaderField: "x-sgraph-access-token")
        request.setValue(secret, forHTTPHeaderField: "x-sgraph-transfer-delete-auth")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failed(what: "stop the link") }
    }

    struct Failed: LocalizedError {
        let what: String
        var errorDescription: String? { "Could not \(what)." }
    }
}
