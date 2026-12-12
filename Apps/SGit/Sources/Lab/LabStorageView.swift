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
    var finished = false
    /// True while this phone is sending it now (the shared upload run is on this transfer).
    var sendingNow = false
    var linkEnds: Date?
    var maxDownloads: Int?
    var stoppedAt: Date?
    var ownDownloads = 0
    var label: String?
    var server: String?
    var percent = 0
    var canResume = false
    var lastDownloadCount: Int?
    var lastServerStatus: String?
    var fileSHA256: String?
    var sourceSHA256: String?
    var copyLabel: String?
    var id: String { "\(way)-\(transferId)" }

    /// True when this transfer sent this file or a copy made from it: by SHA-256 when both sides have one, else by name.
    func belongs(to url: URL, sha256 mine: String?) -> Bool {
        if let mine, fileSHA256 != nil || sourceSHA256 != nil { return fileSHA256 == mine || sourceSHA256 == mine }
        return file == url.lastPathComponent
    }

    /// The row title on a file's own page, where the file's name would only repeat: whom it was for, the copy, or the date.
    var titleOnFilePage: String {
        [label, copyLabel, "\(way == .sent ? "Sent" : "Received") \(date.formatted(date: .abbreviated, time: .shortened))"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The server's last answer, as kept in the journal, when no fresher one is at hand.
    var keptInfo: LabLinkControl.Info? {
        guard lastDownloadCount != nil || lastServerStatus != nil else { return nil }
        return LabLinkControl.Info(status: lastServerStatus ?? "completed", download_count: lastDownloadCount, max_downloads: maxDownloads,
                                   expires_at: nil, is_expired: lastServerStatus == "gone" ? true : nil)
    }

    /// What a list shows as the name: whom or what it was for, else the file's name.
    var title: String { label.map { "\($0) · \(file)" } ?? file }

    /// The lab file this transfer sent or received, when it is still on the phone (matched by name).
    var localFile: URL? {
        let url = LabFiles.folder.appending(path: file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    @MainActor static func all() -> [LabTransferRecord] {
        let run = LabUploadRun.shared
        let live = run.running ? run.transferId : nil
        let sent = LabJournal.all().map { journal in
            LabTransferRecord(
                way: .sent, transferId: journal.transferId, file: journal.file, bytes: journal.fileBytes, date: journal.started,
                status: journal.finished ? "Sent" : journal.dropped == true ? "Stopped and dropped"
                    : journal.canResume ? "Part way: \(journal.sentCount) of \(journal.parts.count) parts, can resume"
                    : "Part way: \(journal.sentCount) of \(journal.parts.count) parts",
                link: journal.finished ? LabKeychain.load(journal.transferId).map { "https://send.sgit.ai/open/#\(journal.transferId)/\(LabKeyText.of($0))" } : nil,
                sha256: journal.plaintextSHA256, finished: journal.finished,
                linkEnds: journal.linkEnds ?? journal.started.addingTimeInterval(7 * 86400),
                maxDownloads: journal.maxDownloads, stoppedAt: journal.stoppedAt, ownDownloads: journal.ownDownloads ?? 0,
                label: journal.label, server: journal.server,
                percent: journal.parts.isEmpty ? 0 : journal.sentCount * 100 / journal.parts.count, canResume: journal.canResume,
                lastDownloadCount: journal.lastDownloadCount, lastServerStatus: journal.lastServerStatus,
                fileSHA256: journal.fileSHA256, sourceSHA256: journal.sourceSHA256, copyLabel: journal.copyLabel)
        }.map { record in
            guard record.transferId == live else { return record }
            var now = record
            now.sendingNow = true
            now.percent = Int(run.fraction * 100)
            return now
        }
        let received = LabDownloadJournal.all().map { journal in
            LabTransferRecord(
                way: .received, transferId: journal.transferId, file: journal.fileName ?? "(not finished)",
                bytes: journal.fileBytes ?? journal.totalBytes, date: journal.started,
                status: journal.finished ? "Received" : "Not all here yet: carry on in Receive",
                link: journal.link, sha256: journal.plaintextSHA256 ?? "", finished: journal.finished)
        }
        return (sent + received).sorted { $0.date > $1.date }
    }

    func forget() {
        switch way {
        case .sent: LabJournal.load(transferId)?.remove()
        case .received: LabDownloadJournal.load(transferId)?.remove()
        }
    }
}

/// A sent link's state in words (cl-1.design's link-control spec, section 2), from what the app keeps and, when it
/// has asked, what the server says. Colour goes on the icon only.
struct LabLinkState: Equatable {
    enum Kind { case sending, working, endingSoon, usedUp, ended, stopped, partWay }
    let kind: Kind
    let words: String
    let symbol: String

    var working: Bool { kind == .working || kind == .endingSoon }

    var colour: Color {
        switch kind {
        case .working, .sending: LabSeries.accent
        case .endingSoon, .partWay: LabPartLook.warning
        default: .secondary
        }
    }

    static func of(_ record: LabTransferRecord, info: LabLinkControl.Info? = nil, now: Date = Date()) -> LabLinkState {
        let short = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        if let stopped = record.stoppedAt {
            return LabLinkState(kind: .stopped, words: "Stopped by you, \(stopped.formatted(short)) \(stopped.formatted(date: .omitted, time: .shortened))",
                                symbol: "xmark.circle")
        }
        if record.sendingNow {
            return LabLinkState(kind: .sending, words: "Sending now · \(record.percent)%", symbol: "arrow.up.circle")
        }
        if !record.finished {
            return LabLinkState(kind: .partWay, words: "Sending stopped at \(record.percent)%\(record.canResume ? ", can resume" : "")",
                                symbol: "pause.circle")
        }
        let info = info ?? record.keptInfo
        if info?.status == "gone" {
            return LabLinkState(kind: .ended, words: "No longer on the server", symbol: "clock")
        }
        let ends = info?.expires_at.map { Date(timeIntervalSince1970: $0 / 1000) } ?? record.linkEnds ?? now
        if info?.status == "deleted" || info?.is_expired == true || ends <= now {
            return LabLinkState(kind: .ended, words: "Ended \(ends.formatted(short))", symbol: "clock")
        }
        let limit = info?.max_downloads ?? record.maxDownloads ?? 0
        let count = info?.download_count.map { max(0, $0 - record.ownDownloads) }
        if limit > 0, let count, count >= limit {
            return LabLinkState(kind: .usedUp, words: "Used up: \(count) of \(limit) downloads", symbol: "link.badge.plus")
        }
        let downloads = count.map { limit > 0 ? " · \($0) of \(limit) downloads" : $0 == 0 ? " · not downloaded yet" : " · downloaded \($0 == 1 ? "once" : $0 == 2 ? "twice" : "\($0) times")" } ?? ""
        if ends.timeIntervalSince(now) < 86400 {
            let day = Calendar.current.isDate(ends, inSameDayAs: now) ? "today" : "tomorrow"
            return LabLinkState(kind: .endingSoon, words: "Ends \(day) at \(ends.formatted(date: .omitted, time: .shortened))\(downloads)",
                                symbol: "clock.badge.exclamationmark")
        }
        return LabLinkState(kind: .working, words: "Works until \(ends.formatted(short))\(downloads)", symbol: "link")
    }
}

enum LabLinkActions {
    /// Ends a sent link on the server, then writes the stop into its journal so the app can say "Stopped by you".
    static func stop(_ record: LabTransferRecord, token: String) async throws {
        guard let serverText = record.server, let server = URL(string: serverText) else {
            throw LabLinkControl.Failed(what: "stop the link: its server is not known")
        }
        try await LabLinkControl.stop(record.transferId, server: server, token: token)
        if var journal = LabJournal.load(record.transferId) {
            journal.stoppedAt = Date()
            journal.save()
        }
    }

    static func info(_ record: LabTransferRecord) async -> LabLinkControl.Info? {
        guard record.way == .sent, record.finished, record.stoppedAt == nil,
              let serverText = record.server, let server = URL(string: serverText),
              let info = try? await LabLinkControl.info(record.transferId, server: server) else { return nil }
        return info
    }

    /// Keeps the server's answers in the journals, so the next list opens with them.
    static func keep(_ answers: [String: LabLinkControl.Info]) {
        for (transferId, info) in answers {
            guard var journal = LabJournal.load(transferId) else { continue }
            journal.lastDownloadCount = info.download_count
            journal.lastServerStatus = info.status
            journal.save()
        }
    }
}

/// One sent or received transfer as a row: thumbnail, name (or whom it was for), and its state in words.
struct LabLinkRow: View {
    let record: LabTransferRecord
    var info: LabLinkControl.Info?
    /// On a file's own page the name would repeat, so the row says whom it was for, the copy or the date instead.
    var onFilePage = false

    var body: some View {
        let state = LabLinkState.of(record, info: info)
        HStack(spacing: 12) {
            if let file = record.localFile {
                LabThumbnailSquare(url: file, side: 44)
            } else {
                Image(systemName: record.way == .sent ? "arrow.up.doc" : "arrow.down.doc")
                    .font(.title3).foregroundStyle(.secondary).frame(width: 44, height: 44)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(onFilePage ? record.titleOnFilePage : record.title).lineLimit(1).truncationMode(.middle)
                if record.way == .sent {
                    Label { Text(state.words).foregroundStyle(.secondary) } icon: { Image(systemName: state.symbol).foregroundStyle(state.colour) }
                        .font(.caption.monospacedDigit())
                } else {
                    Text("\(record.status) · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

/// A 44 pt (or any size) thumbnail of a lab file, from the row cache.
struct LabThumbnailSquare: View {
    let url: URL
    var side: CGFloat = 44
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15))
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: url) {
            let key = LabRowCache.key(url)
            if let cached = LabRowCache.thumbnails[key] { image = cached; return }
            image = await LabFileFacts.thumbnail(url, side: side * 3)
        }
    }
}

/// POC 12, now link control (cl-1.design's spec, Site__Agent__Design site/factory/dinis-cruz/cl-1/design/jobs/
/// sgit-link-control/): working links, ended and stopped, part way, received; Stop and Forget.
struct LabTransfersView: View {
    var shelf: VaultShelf?
    var people: PeopleModel?
    @State private var records: [LabTransferRecord] = []
    @State private var infos: [String: LabLinkControl.Info] = [:]
    @State private var search = ""
    @State private var toStop: LabTransferRecord?
    @State private var toForget: LabTransferRecord?
    @State private var problem: String?

    private var shown: [LabTransferRecord] {
        let words = search.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return records }
        return records.filter { $0.title.localizedCaseInsensitiveContains(words) }
    }

    private func state(_ record: LabTransferRecord) -> LabLinkState { LabLinkState.of(record, info: infos[record.transferId]) }

    var body: some View {
        let sent = shown.filter { $0.way == .sent }
        let working = sent.filter { state($0).working }
        let partWay = sent.filter { state($0).kind == .partWay }
        let sendingNow = sent.filter { state($0).kind == .sending }
        let ended = sent.filter { !state($0).working && state($0).kind != .partWay && state($0).kind != .sending }
        let received = shown.filter { $0.way == .received }
        List {
            if records.isEmpty { Text("Nothing sent or received yet.").foregroundStyle(.secondary) }
            if let problem {
                Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LabPartLook.critical) }
            }
            section("Working links", working)
            section("Sending now", sendingNow)
            section("Not finished", partWay)
            section("Ended and stopped", ended)
            section("Received", received)
        }
        .navigationTitle("Sent and received")
        .searchable(text: $search, prompt: "Search by name")
        .refreshable { await refresh() }
        .onAppear(perform: reload)
        .task { await refresh() }
        .confirmationDialog("Stop this link?", isPresented: Binding(get: { toStop != nil }, set: { if !$0 { toStop = nil } }),
                            titleVisibility: .visible) {
            Button("Stop the link", role: .destructive) { if let record = toStop { Task { await stop(record) } } }
        } message: {
            Text("Anyone who has it will no longer be able to open the file. This cannot be undone.")
        }
        .confirmationDialog(forgetQuestion, isPresented: Binding(get: { toForget != nil }, set: { if !$0 { toForget = nil } }),
                            titleVisibility: .visible) {
            if let record = toForget, state(record).working, LabLinkControl.canStop(record.transferId) {
                Button("Stop and forget", role: .destructive) { Task { await stop(record, forget: true) } }
            }
            Button("Just forget") { if let record = toForget { record.forget(); reload() } }
        } message: {
            Text(forgetWords)
        }
    }

    private var forgetQuestion: String {
        guard let record = toForget, state(record).working else { return "Forget this on this phone?" }
        return "This link still works until \(record.linkEnds?.formatted(.dateTime.weekday(.wide).day().month(.wide)) ?? "it ends"). Stop it as well?"
    }

    private var forgetWords: String {
        guard let record = toForget, state(record).working else { return "It goes from this list. The file stays in your files." }
        return LabLinkControl.canStop(record.transferId)
            ? "Just forget removes it from this phone, and the link keeps working until it ends."
            : "This link cannot be stopped from here (it was sent before links could be stopped). Forgetting it removes it from this phone; it keeps working until it ends."
    }

    @ViewBuilder private func section(_ title: String, _ items: [LabTransferRecord]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { record in
                    NavigationLink {
                        if record.way == .sent {
                            LabLinkPage(record: record, shelf: shelf, people: people)
                        } else {
                            LabTransferDetail(record: record)
                        }
                    } label: {
                        LabLinkRow(record: record, info: infos[record.transferId])
                    }
                    .swipeActions(edge: .trailing) {
                        if record.way == .sent, state(record).working, LabLinkControl.canStop(record.transferId), shelf?.token != nil {
                            Button(role: .destructive) { toStop = record } label: { Label("Stop", systemImage: "xmark.octagon") }
                        }
                        Button {
                            if record.way == .sent, state(record).working { toForget = record } else { record.forget(); reload() }
                        } label: { Label("Forget", systemImage: "eye.slash") }.tint(.gray)
                    }
                }
            }
        }
    }

    private func reload() { records = LabTransferRecord.all() }

    /// Asks about every working link at once and shows the answers together, so rows do not jump one by one.
    private func refresh() async {
        reload()
        let asking = records.filter { $0.way == .sent && $0.finished && $0.stoppedAt == nil }
        let answers = await withTaskGroup(of: (String, LabLinkControl.Info?).self) { group in
            for record in asking { group.addTask { (record.transferId, await LabLinkActions.info(record)) } }
            var found: [String: LabLinkControl.Info] = [:]
            for await (id, info) in group { if let info { found[id] = info } }
            return found
        }
        infos = answers
        LabLinkActions.keep(answers)
    }

    private func stop(_ record: LabTransferRecord, forget: Bool = false) async {
        problem = nil
        guard let token = shelf?.token else { return }
        do {
            try await LabLinkActions.stop(record, token: token)
            if forget { record.forget() }
        } catch {
            problem = error.localizedDescription
        }
        reload()
    }
}

/// A sent link's own page (link-control spec, section 5).
struct LabLinkPage: View {
    @State var record: LabTransferRecord
    var shelf: VaultShelf?
    var people: PeopleModel?
    @State private var info: LabLinkControl.Info?
    @State private var showQR = false
    @State private var copied = false
    @State private var confirmStop = false
    @State private var confirmForget = false
    @State private var stopping = false
    @State private var problem: String?
    @State private var sendAgain: LabSendTarget?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = LabLinkState.of(record, info: info)
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: state.symbol).font(.system(size: 32)).foregroundStyle(state.colour).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.words).font(.title3.weight(.semibold))
                        Text("Sent \(record.date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if state.working, let link = record.link {
                Section("The link") {
                    Text(link).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    HStack {
                        Button {
                            Clipboard.copySecret(link)
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        ShareLink(item: LabSentSheet.message(link, fileName: record.file, ends: record.linkEnds)) {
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
                }
            } else if !state.working, state.kind != .partWay, let file = record.localFile, shelf != nil {
                Section {
                    Button { sendAgain = LabSendTarget(url: file) } label: {
                        Label("Send again", systemImage: "arrow.up.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } footer: {
                    Text("A new link for the same file.")
                }
            }
            Section {
                LabValue(name: "Works until", value: record.linkEnds?.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) ?? "–")
                LabValue(name: "Downloads", value: downloadWords)
            }
            Section("The file") {
                if let file = record.localFile {
                    NavigationLink { LabFileView(url: file, shelf: shelf, people: people) } label: { LabFileRow(url: file) }
                } else {
                    LabValue(name: record.file, value: LabFormat.bytes(record.bytes))
                    Text("Not on this phone any more").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if state.working {
                Section {
                    if LabLinkControl.canStop(record.transferId) {
                        Button(role: .destructive) { confirmStop = true } label: {
                            Label(stopping ? "Stopping…" : "Stop the link now", systemImage: "xmark.octagon").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(stopping || shelf?.token == nil)
                    } else {
                        Text("Not for this link: it was sent before links could be stopped. It works until it ends.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let problem {
                        Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LabPartLook.critical) }
                    }
                }
            }
            Section {
                DisclosureGroup("Details") {
                    LabValue(name: "Transfer", value: record.transferId)
                    LabValue(name: "Sent at", value: record.date.formatted(date: .abbreviated, time: .standard))
                    LabValue(name: "Size sent", value: LabFormat.bytes(record.bytes))
                    if !record.sha256.isEmpty {
                        Text("SHA-256 \(record.sha256)").font(.caption2.monospaced()).textSelection(.enabled)
                    }
                    if let label = record.label { LabValue(name: "For", value: label) }
                }
            }
            Section {
                Button("Forget on this phone") {
                    if state.working {
                        confirmForget = true
                    } else {
                        record.forget()
                        dismiss()
                    }
                }
            } footer: {
                Text(state.working ? "Forgetting removes it from this phone; the link keeps working until it ends unless you stop it first."
                                   : "Forgetting removes it from this phone.")
            }
        }
        .navigationTitle(record.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await ask() }
        .task { await ask() }
        .confirmationDialog("Stop this link?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop the link", role: .destructive) { Task { await stop() } }
        } message: {
            Text("Anyone who has it will no longer be able to open the file. This cannot be undone.")
        }
        .confirmationDialog("Forget on this phone?", isPresented: $confirmForget, titleVisibility: .visible) {
            if state.working, LabLinkControl.canStop(record.transferId), shelf?.token != nil {
                Button("Stop and forget", role: .destructive) { Task { await stop(thenForget: true) } }
            }
            Button(state.working ? "Just forget" : "Forget") {
                record.forget()
                dismiss()
            }
        } message: {
            Text(state.working ? "This link still works. Stop it as well?" : "It goes from this phone's list.")
        }
        .sheet(item: $sendAgain) { target in
            if let shelf { LabSendSheet(url: target.url, shelf: shelf) }
        }
    }

    private func ask() async {
        info = await LabLinkActions.info(record)
        if let info { LabLinkActions.keep([record.transferId: info]) }
    }

    private var downloadWords: String {
        let info = info ?? record.keptInfo
        let limit = info?.max_downloads ?? record.maxDownloads ?? 0
        let limitWords = limit == 0 ? "no limit" : "up to \(limit)"
        guard let count = info?.download_count else { return limit == 0 ? "No limit" : "Up to \(limit)" }
        return "\(max(0, count - record.ownDownloads)) so far, \(limitWords)"
    }

    private func stop(thenForget: Bool = false) async {
        guard let token = shelf?.token else { return }
        stopping = true
        problem = nil
        do {
            try await LabLinkActions.stop(record, token: token)
            if thenForget {
                record.forget()
                dismiss()
            } else {
                record.stoppedAt = Date()
            }
        } catch {
            problem = error.localizedDescription
        }
        stopping = false
    }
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
