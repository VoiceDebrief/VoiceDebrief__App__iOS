import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Bytes in a folder and everything under it.
enum LabDisk {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "lab", directoryHint: .isDirectory)
    }

    static func bytes(_ folder: URL) -> Int {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in walker { total += LabFiles.size(url) }
        return total
    }

    static func empty(_ folder: URL) {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in found { try? FileManager.default.removeItem(at: url) }
    }
}

/// POC 11: what the lab keeps on this phone: the files (brought in, made smaller, received), the parts waiting to be
/// sent again, the downloads in progress, the logs; watch, save or delete any of it.
struct LabPhoneView: View {
    @State private var files: [URL] = []
    @State private var preview: URL?
    @State private var note: String?
    @State private var confirmAll = false
    @State private var sizes: [String: Int] = [:]

    var body: some View {
        List {
            Section {
                LabValue(name: "Files in the lab", value: LabFormat.bytes(sizes["files"] ?? 0))
                LabValue(name: "Downloads not finished", value: LabFormat.bytes(sizes["downloads"] ?? 0))
                LabValue(name: "Parts waiting to be sent again", value: LabFormat.bytes(sizes["spool"] ?? 0))
                LabValue(name: "Logs and journals", value: LabFormat.bytes(sizes["logs"] ?? 0))
                LabValue(name: "Free on this phone", value: LabFormat.bytes(LabFiles.freeBytes))
            } header: {
                Text("Space used")
            } footer: {
                Text("All of it is inside this app only. Nothing here is copied to Photos unless you press Save to Photos. Deleting the app deletes all of it.")
            }
            Section("Files") {
                if files.isEmpty { Text("No files. Bring one in with POC 1, or receive one with POC 10.").foregroundStyle(.secondary) }
                ForEach(files, id: \.self) { url in row(url) }
                    .onDelete { offsets in
                        for index in offsets { try? FileManager.default.removeItem(at: files[index]) }
                        reload()
                    }
            }
            if let note { Section { Text(note).font(.callout) } }
            Section {
                Button("Delete the parts waiting to be sent again", role: .destructive) {
                    LabDisk.empty(LabSpool.folder)
                    reload()
                }
                .disabled(LabUploadRun.shared.running)
                Button("Delete unfinished downloads", role: .destructive) {
                    for journal in LabDownloadJournal.all() where !journal.finished { journal.remove() }
                    reload()
                }
                .disabled(LabDownloadRun.shared.running)
                Button("Delete every file in the lab", role: .destructive) { confirmAll = true }
                    .disabled(LabUploadRun.shared.running || LabDownloadRun.shared.running)
            } footer: {
                Text("The list of what was sent and received (POC 12) and its keys are kept until you forget each one there.")
            }
        }
        .navigationTitle("POC 11")
        .onAppear(perform: reload)
        .quickLookPreview($preview, in: files)
        .confirmationDialog("Delete every file in the lab?", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("Delete \(files.count) files", role: .destructive) {
                LabDisk.empty(LabFiles.folder)
                reload()
            }
        } message: {
            Text("Files already sent stay on the server until their transfer expires; their links still work.")
        }
    }

    private func reload() {
        files = LabFiles.all()
        sizes = [
            "files": LabDisk.bytes(LabFiles.folder),
            "downloads": LabDisk.bytes(LabDownloadJournal.folder),
            "spool": LabDisk.bytes(LabSpool.folder),
            "logs": LabDisk.bytes(LabJournal.folder) + LabDisk.bytes(LabLogFile.archiveFolder)
                + LabFiles.size(LabLogFile.url(LabUploadRun.logName)),
        ]
    }

    private func row(_ url: URL) -> some View {
        let type = UTType(filenameExtension: url.pathExtension)
        let isVideo = type?.conforms(to: .movie) ?? false
        let isImage = type?.conforms(to: .image) ?? false
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? nil
        return VStack(alignment: .leading, spacing: 6) {
            Button { preview = url } label: {
                HStack {
                    Image(systemName: isVideo ? "film" : isImage ? "photo" : "doc").frame(width: 24)
                    VStack(alignment: .leading) {
                        Text(url.lastPathComponent).lineLimit(2)
                        Text("\(LabFormat.bytes(LabFiles.size(url)))\(created.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            HStack(spacing: 16) {
                Button("Watch", systemImage: "play.circle") { preview = url }
                if isVideo || isImage {
                    Button("Photos", systemImage: "photo.badge.plus") {
                        Task {
                            do {
                                try await PhotoLibrary.save(url, isVideo: isVideo)
                                note = "\(url.lastPathComponent) saved to Photos."
                            } catch {
                                note = "Photos said no: \(error.localizedDescription)"
                            }
                        }
                    }
                }
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(.vertical, 2)
    }
}

/// One thing sent or received, for the list.
struct LabTransferRecord: Identifiable {
    enum Way { case sent, received }
    let way: Way
    let transferId: String
    let file: String
    let bytes: Int
    let date: Date
    let status: String
    let link: String?
    let sha256: String
    var id: String { "\(way)-\(transferId)" }

    static func all() -> [LabTransferRecord] {
        let sent = LabJournal.all().map { journal in
            LabTransferRecord(
                way: .sent, transferId: journal.transferId, file: journal.file, bytes: journal.fileBytes, date: journal.started,
                status: journal.finished ? "Sent" : journal.dropped == true ? "Stopped and dropped"
                    : journal.canResume ? "Part way: \(journal.sentCount) of \(journal.parts.count) parts, can resume"
                    : "Part way: \(journal.sentCount) of \(journal.parts.count) parts",
                link: journal.finished ? LabKeychain.load(journal.transferId).map { "https://send.sgit.ai/open/#\(journal.transferId)/\(LabKeyText.of($0))" } : nil,
                sha256: journal.plaintextSHA256)
        }
        let received = LabDownloadJournal.all().map { journal in
            LabTransferRecord(
                way: .received, transferId: journal.transferId, file: journal.fileName ?? "(not finished)",
                bytes: journal.fileBytes ?? journal.totalBytes, date: journal.started,
                status: journal.finished ? "Received" : "Part way: \(journal.done.count) parts here",
                link: journal.link, sha256: journal.plaintextSHA256 ?? "")
        }
        return (sent + received).sorted { $0.date > $1.date }
    }

    func forget() {
        switch way {
        case .sent: LabJournal.all().first { $0.transferId == transferId }?.remove()
        case .received: LabDownloadJournal.load(transferId)?.remove()
        }
    }
}

/// POC 12: every transfer sent or received on this phone, with its link and QR code, kept until you forget it.
struct LabTransfersView: View {
    @State private var records: [LabTransferRecord] = []

    var body: some View {
        List {
            Section {
                if records.isEmpty { Text("Nothing sent or received yet.").foregroundStyle(.secondary) }
                ForEach(records) { record in
                    NavigationLink { LabTransferDetail(record: record) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(record.file, systemImage: record.way == .sent ? "arrow.up.circle" : "arrow.down.circle")
                                .lineLimit(2)
                            Text("\(record.status) · \(LabFormat.bytes(record.bytes)) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(record.transferId).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { records[index].forget() }
                    reload()
                }
            } footer: {
                Text("The keys are in this phone's Keychain, never in a file. Swipe to forget one: its link is then gone from this phone (the transfer stays on the server until it expires).")
            }
        }
        .navigationTitle("POC 12")
        .onAppear(perform: reload)
    }

    private func reload() { records = LabTransferRecord.all() }
}

struct LabTransferDetail: View {
    let record: LabTransferRecord
    @State private var copied = false

    var body: some View {
        List {
            Section {
                LabValue(name: record.way == .sent ? "Sent" : "Received", value: record.date.formatted(date: .abbreviated, time: .shortened))
                LabValue(name: "File", value: record.file)
                LabValue(name: "Size", value: LabFormat.bytes(record.bytes))
                LabValue(name: "Status", value: record.status)
                LabValue(name: "Transfer", value: record.transferId)
                if !record.sha256.isEmpty {
                    Text("sha256 \(record.sha256)").font(.caption2.monospaced()).textSelection(.enabled)
                }
            }
            if let link = record.link {
                Section {
                    if let image = QRCode.image(link) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                            .frame(maxWidth: 260).frame(maxWidth: .infinity)
                            .accessibilityLabel("QR code of the link")
                    }
                    ShareLink(item: link) { Label("Share the link", systemImage: "square.and.arrow.up") }
                    Button {
                        Clipboard.copySecret(link)
                        copied = true
                    } label: {
                        Label(copied ? "Copied (gone from the clipboard in 2 minutes)" : "Copy the link", systemImage: "doc.on.doc")
                    }
                    NavigationLink { LabDownloadView(initialLink: link).tracked("lab.poc10") } label: {
                        Label("Download it here (POC 10)", systemImage: "arrow.down.circle")
                    }
                } header: {
                    Text("Link")
                } footer: {
                    Text("Whoever has this link or QR code can open the file: the key is the part after the #.")
                }
            } else if record.way == .sent {
                Section { Text("No link: the transfer did not finish. Resume it in POC 2 or POC 4 while its part URLs are valid.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(record.file)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The last ten runs' logs, kept on disk.
struct LabPastRunsView: View {
    var body: some View {
        let runs = LabLogFile.archived()
        List {
            if runs.isEmpty { Text("None yet: a run's log is kept here when the next run starts.").foregroundStyle(.secondary) }
            ForEach(runs, id: \.self) { url in
                NavigationLink(url.deletingPathExtension().lastPathComponent) {
                    LabLogScreen(title: url.deletingPathExtension().lastPathComponent) { LabLogFile.load(url: url) }
                }
                .font(.callout.monospaced())
            }
        }
        .navigationTitle("Earlier runs")
    }
}
