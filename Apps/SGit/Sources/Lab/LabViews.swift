import PhotosUI
import SGitVault
import SwiftUI
import UniformTypeIdentifiers

/// The files brought into the lab, kept in the app's own folder until deleted.
enum LabFiles {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "lab/files", directoryHint: .isDirectory)
    }

    static func all() -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                                                                   options: [.skipsHiddenFiles])) ?? []
        return found.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    /// Moves a received file into the lab, keeping its name (a number is added if taken).
    static func adopt(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var target = folder.appending(path: url.lastPathComponent)
        var count = 2
        while FileManager.default.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            target = folder.appending(path: ext.isEmpty ? "\(base) \(count)" : "\(base) \(count).\(ext)")
            count += 1
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    static var freeBytes: Int {
        let values = try? folder.deletingLastPathComponent().deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Int(values?.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

/// The lab: one row per proof of concept. Each says plainly whether it is built.
struct LabHome: View {
    let shelf: VaultShelf
    let people: PeopleModel

    var body: some View {
        List {
            Section {
                NavigationLink { LabIntakeView(shelf: shelf, people: people).tracked("lab.poc1") } label: {
                    row("POC 1: Bring a file in", "Photos (the original, not converted) or Files, copied into the app with its size, time and SHA-256.", built: true)
                }
                NavigationLink { LabSendView(shelf: shelf).tracked("lab.poc2") } label: {
                    row("POC 2: Encrypt and send in parts", "An SG/Send transfer: encrypted while it uploads, parts in parallel (you set how many), every part, hash and request on screen, then verified by downloading it back.", built: true)
                }
                NavigationLink { LabLockView(shelf: shelf).tracked("lab.poc3") } label: {
                    row("POC 3: Keep going when the phone locks", "Asks iOS for a continued-processing task when you press Send: the upload goes on in the background, with its progress on the Lock Screen.", built: true)
                }
                NavigationLink { LabResumeView(shelf: shelf).tracked("lab.poc4") } label: {
                    row("POC 4: Resume after a stop", "Pause keeps the parts on the server; resume sends only the missing ones, the file encrypted again with the same key.", built: true)
                }
                NavigationLink { LabMediaView().tracked("lab.poc5") } label: {
                    row("POC 5: See it, cut it, make it smaller", "Watch a video, choose the part to send or split it into pieces, and make it 1080p, 720p, 540p, 480p or sound only.", built: true)
                }
                NavigationLink { LabTranscriptView(people: people).tracked("lab.poc6") } label: {
                    row("POC 6: Transcript on the phone", "The sound of a file transcribed on the phone with Apple's speech model, kept as text and sendable to an agent.", built: true)
                }
                NavigationLink { LabNetworkView().tracked("lab.poc7") } label: {
                    row("POC 7: Wi-Fi only, or slow on mobile data", "The network the phone is on, and the rule uploads follow.", built: true)
                }
                NavigationLink { LabSpeedView(shelf: shelf).tracked("lab.poc9") } label: {
                    row("POC 9: Network tester", "Where a request's time goes (DNS, TCP, TLS, send, wait, receive), and whether four parts in parallel beat one, for uploads and downloads at 5, 10 or 20 MiB, repeated; designed by cl-1.design.", built: true)
                }
                NavigationLink { LabAgentView(people: people).tracked("lab.poc8") } label: {
                    row("POC 8: Talk to an agent", "Messages, the last run's log and the links of files you choose, sealed to an agent's key and left in its inbox.", built: true)
                }
                NavigationLink { LabDownloadView().tracked("lab.poc10") } label: {
                    row("POC 10: Receive a file", "A send.sgit.ai link typed, pasted or scanned: downloaded in parallel parts with the same dashboard, decrypted and checked on the phone, then watch it or save it to Photos or Files.", built: true)
                }
                NavigationLink { LabPhoneView().tracked("lab.poc11") } label: {
                    row("POC 11: What is on this phone", "Every file the lab keeps, with its size: watch it, save it to Photos, share it, or delete it; and the space used by parts and logs.", built: true)
                }
                NavigationLink { LabTransfersView(shelf: shelf, people: people).tracked("lab.poc12") } label: {
                    row("POC 12: Sent and received", "Every transfer from this phone, with its link and QR code, kept until you forget it.", built: true)
                }
                NavigationLink { LabServerAsksView().tracked("lab.asks") } label: {
                    row("For the SG/Send team", "What the lab needs from the server (signing part URLs again, listing parts, checksums), as markdown to copy.", built: true)
                }
            } header: {
                Text("Built")
            } footer: {
                Text("Everything sent is encrypted on this phone first. The server only ever holds ciphertext.")
            }
            Section("Planned") {
                Text("Uploads through a background session (parts as files, handed to iOS). Resuming after more than an hour needs the server to sign part URLs again: asked of the SG/Send team (see For the SG/Send team above).")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Large file lab")
        .onAppear { _ = LabNetworkWatch.shared }
    }

    private func row(_ title: String, _ detail: String, built: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if !built { Text("Planned").font(.caption).foregroundStyle(.secondary) }
            }
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// POC 1: getting a large file into the app without converting it and without holding it in memory.
struct LabIntakeView: View {
    var shelf: VaultShelf?
    var people: PeopleModel?
    @State private var photo: PhotosPickerItem?
    @State private var copying = false
    @State private var meter = LabCopyMeter()
    @State private var importing = false
    @State private var busy: String?
    @State private var started = Date()
    @State private var files: [URL] = LabFiles.all()
    @State private var log: [LabEvent] = []
    @State private var clock = Date()
    @State private var sendTarget: URL?
    @State private var watchTarget: URL?
    @State private var cutTarget: URL?
    @State private var deleteTarget: URL?
    @State private var renameTarget: URL?
    @State private var newName = ""
    @State private var blocked: String?

    var body: some View {
        List {
            Section {
                PhotosPicker(selection: $photo, matching: .any(of: [.videos, .images]), preferredItemEncoding: .current) {
                    Label("From Photos (original)", systemImage: "photo.on.rectangle")
                }
                Button { importing = true } label: { Label("From Files", systemImage: "folder") }
                if let busy {
                    if copying {
                        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                            LabCopyProgress(title: busy, started: started, meter: meter)
                        }
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Label("\(busy) \(LabFormat.duration(Date().timeIntervalSince(started)))", systemImage: "hourglass")
                        }
                    }
                }
                LabValue(name: "Free space", value: LabFormat.bytes(LabFiles.freeBytes))
            } footer: {
                Text("Photos is asked for the file as it is stored (no conversion where it can). Copies go file to file; nothing is loaded whole into memory.")
            }
            Section {
                if files.isEmpty { Text("No files yet").foregroundStyle(.secondary) }
                ForEach(files, id: \.self) { url in
                    NavigationLink { LabFileView(url: url, shelf: shelf, people: people) } label: { LabFileRow(url: url) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { askDelete(url) } label: { Label("Delete", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            if shelf != nil {
                                Button { sendTarget = url } label: { Label("Send", systemImage: "lock.shield") }.tint(LabSeries.accent)
                            }
                        }
                        .contextMenu { menu(url) }
                }
            } header: {
                Text("In the lab")
            } footer: {
                if !files.isEmpty { Text("Tap a file to watch it, see what it holds, rename it, cut it, send it or delete it.") }
            }
            if !log.isEmpty {
                Section("Log, newest first") { LabLogList(events: Array(log.reversed())) }
            }
        }
        .navigationTitle("POC 1")
        .onAppear { files = LabFiles.all() }
        .sheet(item: Binding(get: { sendTarget.map(LabSendTarget.init) }, set: { sendTarget = $0?.url })) { target in
            if let shelf { LabSendSheet(url: target.url, shelf: shelf) { _ in watchTarget = target.url } }
        }
        .navigationDestination(item: $watchTarget) { url in LabFileView(url: url, shelf: shelf, people: people) }
        .navigationDestination(item: $cutTarget) { url in LabMediaView(initial: url) }
        .confirmationDialog("Delete \(deleteTarget?.lastPathComponent ?? "this file")?",
                            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
                            titleVisibility: .visible) {
            Button("Delete from this phone", role: .destructive) {
                if let url = deleteTarget { remove(url) }
                deleteTarget = nil
            }
        } message: {
            Text(LabFileView.deleteWords)
        }
        .alert("Not now", isPresented: Binding(get: { blocked != nil }, set: { if !$0 { blocked = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blocked ?? "")
        }
        .alert("Rename", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Name", text: $newName).textInputAutocapitalization(.never)
            Button("Cancel", role: .cancel) { renameTarget = nil }
            Button("Rename") { rename() }
        } message: {
            Text("Leave the extension off to keep it as it is.")
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await take(photo: item) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await take(file: url) } }
        }
    }

    private func note(_ level: Int, _ stage: String, _ text: String) {
        log.append(LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text))
    }

    @ViewBuilder private func menu(_ url: URL) -> some View {
        if shelf != nil {
            Button { sendTarget = url } label: { Label("Send encrypted", systemImage: "lock.shield") }
        }
        if LabFileFacts.isVideo(url) {
            Button { cutTarget = url } label: { Label("Trim or make smaller", systemImage: "scissors") }
        }
        Button {
            if let reason = LabFiles.busyReason(url) { blocked = reason; return }
            newName = url.deletingPathExtension().lastPathComponent
            renameTarget = url
        } label: { Label("Rename", systemImage: "pencil") }
        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        if LabFileFacts.isVideo(url) || LabFileFacts.isImage(url) {
            Button {
                Task {
                    do {
                        try await PhotoLibrary.save(url, isVideo: LabFileFacts.isVideo(url))
                        note(2, "photos", "Saved \(url.lastPathComponent) to Photos")
                    } catch {
                        blocked = error.localizedDescription
                    }
                }
            } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
        }
        Divider()
        Button(role: .destructive) { askDelete(url) } label: { Label("Delete", systemImage: "trash") }
    }

    private func askDelete(_ url: URL) {
        if let reason = LabFiles.busyReason(url) { blocked = reason; return }
        deleteTarget = url
    }

    private func rename() {
        guard let url = renameTarget else { return }
        renameTarget = nil
        do {
            let renamed = try LabFiles.rename(url, to: newName)
            note(2, "rename", "\(url.lastPathComponent) is now \(renamed.lastPathComponent)")
        } catch {
            blocked = error.localizedDescription
        }
        files = LabFiles.all()
    }

    private func remove(_ url: URL) {
        if let reason = LabFiles.busyReason(url) {
            blocked = reason
            return
        }
        do {
            try LabFiles.delete(url)
            note(2, "delete", "Deleted \(url.lastPathComponent)")
        } catch {
            note(1, "delete", "Could not delete \(url.lastPathComponent): \(error.localizedDescription)")
        }
        files = LabFiles.all()
    }

    private func take(photo item: PhotosPickerItem) async {
        busy = "Getting the original from Photos"
        started = Date()
        meter.reset()
        copying = true
        note(2, "photos", "Asking Photos for the original (types: \(item.supportedContentTypes.map(\.identifier).joined(separator: ", ")))")
        let meter = self.meter
        let result: Result<PickedFile?, Error> = await withCheckedContinuation { continuation in
            let progress = item.loadTransferable(type: PickedFile.self) { result in continuation.resume(returning: result) }
            meter.watch(progress)
        }
        copying = false
        switch result {
        case .success(let picked?): await adopt(picked.url, from: "Photos")
        case .success(nil): note(1, "photos", "Photos gave nothing back")
        case .failure(let error): note(1, "photos", "Photos failed: \(error.localizedDescription)")
        }
        busy = nil
    }

    private func take(file url: URL) async {
        busy = "Copying from Files"
        started = Date()
        meter.reset()
        copying = true
        let meter = self.meter
        let copied = await Task.detached { LabCopy.fromFiles(url, meter: meter) }.value
        copying = false
        if let copied { await adopt(copied, from: "Files") } else { note(1, "files", "Could not read \(url.lastPathComponent)") }
        busy = nil
    }

    private func adopt(_ url: URL, from source: String) async {
        let copySeconds = Date().timeIntervalSince(started)
        do {
            let kept = try LabFiles.adopt(url)
            let bytes = LabFiles.size(kept)
            note(2, "copy", "\(source): \(kept.lastPathComponent), \(LabFormat.bytes(bytes)) in \(LabFormat.duration(copySeconds)) (\(String(format: "%.0f", Double(bytes) / max(copySeconds, 0.001) / 1_048_576)) MiB/s)")
            files = LabFiles.all()
            busy = "Checking (SHA-256)"
            let hashStart = Date()
            let hash = await Task.detached { try? VaultFileCipher.sha256(of: kept) }.value
            let hashSeconds = Date().timeIntervalSince(hashStart)
            LabFiles.save(LabFileRecord(sha256: hash, source: source, added: Date()), for: kept)
            note(3, "hash", "sha256 \(hash ?? "could not be worked out") in \(LabFormat.duration(hashSeconds)) (\(String(format: "%.0f", Double(bytes) / max(hashSeconds, 0.001) / 1_048_576)) MiB/s)")
        } catch {
            note(1, "copy", "Could not keep the file: \(error.localizedDescription)")
        }
    }
}

/// POC 2: send one lab file as an SG/Send transfer, encrypting while uploading, with the three levels of detail.
struct LabSendView: View {
    let shelf: VaultShelf
    /// The file to start on, when opened from a file's page.
    var initial: URL?
    @Bindable private var run = LabUploadRun.shared
    @State private var chosen: URL?
    @State private var level = 2
    @AppStorage("lab.server") private var serverText = "https://dev.send.sgraph.ai"

    var body: some View {
        List {
            if run.phase != .idle {
                Section { LabTransferDashboard(run: run) }
                controls
                outcome
            }
            setup
            if run.phase == .idle && run.restored {
                Section("The last run, read back from disk") {
                    LabLogList(events: Array(run.events.suffix(8).reversed()))
                    NavigationLink {
                        LabLogScreen(title: "Last run's log") { run.events }
                    } label: {
                        Label("The whole log (\(run.events.count) lines)", systemImage: "list.bullet.rectangle")
                    }
                }
            }
            if run.phase != .idle {
                Section {
                    Picker("Detail", selection: $level) {
                        Text("Simple").tag(1)
                        Text("Stages").tag(2)
                        Text("Everything").tag(3)
                    }
                    .pickerStyle(.segmented)
                }
                if level >= 2 { levelTwo }
                if level >= 3 { levelThree }
                Section("Latest") {
                    LabLogList(events: Array(run.events.filter { $0.level <= level }.suffix(8).reversed()))
                    NavigationLink {
                        LabLogScreen(title: "POC 2 log") { run.events }
                    } label: {
                        Label("The whole log (\(run.events.count) lines)", systemImage: "list.bullet.rectangle")
                    }
                    NavigationLink { LabPastRunsView() } label: {
                        Label("Earlier runs (the last 10 kept)", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
        }
        .navigationTitle("POC 2")
        .scrollDismissesKeyboard(.immediately)
        .onAppear { if chosen == nil { chosen = initial ?? LabFiles.all().first } }
    }

    /// Start, pause, resume, try again, stop, send again: all in one place.
    private var controls: some View {
        Section {
            if run.running {
                if run.heldParts > 0 {
                    Button { run.retryNow() } label: {
                        Label("Try the \(run.heldParts) waiting parts again now", systemImage: "arrow.clockwise.circle.fill")
                    }
                }
                Button { run.pause() } label: { Label("Pause, keep what is sent", systemImage: "pause.circle") }
                Button(role: .destructive) { run.stop() } label: { Label("Stop and drop it", systemImage: "xmark.circle") }
            } else {
                if run.canResumeLast {
                    Button { run.resumeLast() } label: {
                        Label("Resume: send the \(run.parts.count - run.sentParts) missing parts", systemImage: "play.circle.fill")
                    }
                }
                Button { send() } label: {
                    Label(run.phase == .done ? "Send the file chosen below (a new transfer)" : "Start again from the beginning (a new transfer)", systemImage: "arrow.counterclockwise.circle")
                }
                .disabled(chosen == nil || shelf.token == nil)
            }
            Toggle("Resume by itself when the app is back in front", isOn: $run.autoResume)
        } footer: {
            Text("A part that fails six times waits, encrypted on this phone, and is tried again in rounds (sooner when the network changes). Resume sends only the parts without an ETag; it works while the part URLs are valid (an hour today).")
        }
    }

    private func send() {
        guard let chosen, let server = URL(string: serverText), let token = shelf.token else { return }
        run.start(file: chosen, server: server, token: token)
    }

    private var setup: some View {
        Section {
            NavigationLink {
                LabFileChooser(chosen: $chosen)
            } label: {
                if let chosen {
                    LabFileRow(url: chosen)
                } else {
                    Label("Choose a file", systemImage: "doc.badge.plus")
                }
            }
            .disabled(run.running)
            TextField("Server", text: $serverText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.callout.monospaced())
            Picker("Part size", selection: $run.partMiB) {
                Text("5 MiB").tag(5)
                Text("10 MiB").tag(10)
            }
            .disabled(run.running)
            Stepper("Parts in flight: \(run.workers)\(run.workers == 0 ? " (paused)" : "")", value: $run.workers, in: 0...16)
            Toggle("Keep the screen on while sending", isOn: $run.keepAwake)
            Toggle("Keep going when the phone locks (POC 3)", isOn: $run.continueWhenLocked)
                .disabled(run.running)
            if run.phase == .idle {
                Button { send() } label: {
                    Label("Encrypt and send", systemImage: "arrow.up.circle.fill")
                }
                .disabled(chosen == nil || shelf.token == nil)
            }
        } header: {
            Text("Send")
        } footer: {
            if shelf.token == nil {
                Text("Add the access key for the server in Settings first.")
            } else {
                Text("Parts in flight can be changed while it runs; 0 pauses. A part with no byte moving for 45 s is tried again. Pause keeps the parts on the server for POC 4; Stop drops them. The network rule is set in POC 7. Bring files in with POC 1; share with an agent in POC 8.")
            }
        }
    }

    @ViewBuilder private var outcome: some View {
        if run.problem != nil || run.link != nil {
            Section {
                if let problem = run.problem { Text(problem).foregroundStyle(.red) }
                if let link = run.link {
                    ShareLink(item: link) { Label("Share the link", systemImage: "square.and.arrow.up") }
                    if let image = QRCode.image(link) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 220)
                            .frame(maxWidth: .infinity)
                    }
                    Text(link).font(.caption.monospaced()).textSelection(.enabled)
                    Button {
                        if let token = shelf.token { run.verify(token: token) }
                    } label: {
                        Label(run.verifying ? "Verifying…" : "Download it back and verify", systemImage: "checkmark.shield")
                    }
                    .disabled(run.verifying || run.linkDownloads > 0)
                    if run.linkDownloads > 0 {
                        Text("Not for a link with a download limit: the server counts this check as a download.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let text = run.verifyText { Text(text).font(.callout) }
                }
            }
        }
    }

    private var levelTwo: some View {
        Section("Stages") {
            LabValue(name: "File", value: "\(run.fileName), \(LabFormat.bytes(run.fileBytes))")
            LabValue(name: "Encrypted", value: "\(LabFormat.bytes(run.encryptedBytes)) of \(LabFormat.bytes(run.ciphertextBytes))")
            LabValue(name: "Sent (confirmed)", value: LabFormat.bytes(run.sentBytes))
            LabValue(name: "Moving now", value: "\(LabFormat.bytes(run.inFlightBytes)) in \(run.sendingParts) parts")
            LabValue(name: "Speed, last 10 s", value: String(format: "%.2f Mbit/s", run.liveMbps))
            LabValue(name: "Part size", value: LabFormat.bytes(run.partBytes))
            if let expires = run.expiresAt {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    LabValue(name: "Part URLs expire in", value: LabFormat.duration(max(0, expires.timeIntervalSinceNow)))
                }
            }
            if run.encryptSeconds > 0 { LabValue(name: "AES time", value: String(format: "%.2f s", run.encryptSeconds)) }
            if let continued = run.continuedStatus { LabValue(name: "When locked", value: continued) }
            if let id = run.transferId { LabValue(name: "Transfer", value: id) }
        }
    }

    private var levelThree: some View {
        Group {
            Section("Parts") {
                ForEach(run.parts.filter { $0.state != .waiting }) { part in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Part \(part.number) · \(part.state.rawValue) · \(LabFormat.bytes(part.bytes))\(part.ms > 0 ? " · \(part.ms) ms · \(String(format: "%.1f", part.mbps)) Mbit/s" : "")\(part.attempts > 1 ? " · attempt \(part.attempts)" : "")")
                            .font(.caption.monospacedDigit())
                        if part.state == .sending {
                            ProgressView(value: Double(part.sentBytes), total: Double(max(part.bytes, 1)))
                            Text("\(LabFormat.bytes(part.sentBytes)) of \(LabFormat.bytes(part.bytes)) handed to the network")
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text("sha256 \(part.sha256)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                        if !part.etag.isEmpty {
                            Text("ETag \(part.etag)\(part.etag == part.md5 ? " = md5" : " ≠ md5 \(part.md5)")")
                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !run.plaintextSHA256.isEmpty {
                Section("Hashes of the whole") {
                    Text("plaintext sha256 \(run.plaintextSHA256)").font(.caption2.monospaced()).textSelection(.enabled)
                    Text("ciphertext sha256 \(run.ciphertextSHA256)").font(.caption2.monospaced()).textSelection(.enabled)
                }
            }
        }
    }
}

/// Level 1, pinned at the top while scrolling: the bar (bytes confirmed and moving), parts, time and speed.
struct LabProgressBanner: View {
    let run: LabUploadRun

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: Double(run.movedBytes), total: Double(max(run.ciphertextBytes, 1)))
                HStack {
                    Text(headline).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(String(format: "%.0f%%", 100 * Double(run.movedBytes) / Double(max(run.ciphertextBytes, 1))))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                Text("\(run.sentParts) of \(run.parts.count) parts sent\(run.heldParts > 0 ? ", \(run.heldParts) waiting" : "") · \(LabFormat.duration(run.elapsed)) · \(String(format: "%.2f", run.liveMbps)) Mbit/s now")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let last = run.events.last {
                    Text(last.text).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    private var headline: String { run.headline }
}

/// The whole log on its own screen: filter by detail and stage, newest first or oldest first, share as text.
struct LabLogScreen: View {
    let title: String
    let events: () -> [LabEvent]
    @State private var level = 3
    @State private var stage = ""
    @State private var newestFirst = true

    var body: some View {
        let all = events()
        let stages = Array(Set(all.map(\.stage))).sorted()
        let shown = all.filter { $0.level <= level && (stage.isEmpty || $0.stage == stage) }
        List {
            Section {
                Picker("Detail", selection: $level) {
                    Text("Simple").tag(1)
                    Text("Stages").tag(2)
                    Text("Everything").tag(3)
                }
                .pickerStyle(.segmented)
                Picker("Stage", selection: $stage) {
                    Text("All stages").tag("")
                    ForEach(stages, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Newest first", isOn: $newestFirst)
                ShareLink(item: LabLogScreen.text(all)) { Label("Share the whole log as text", systemImage: "square.and.arrow.up") }
            } footer: {
                Text("\(shown.count) of \(all.count) lines. Times are seconds since the start.")
            }
            Section { LabLogList(events: newestFirst ? Array(shown.reversed()) : shown) }
        }
        .navigationTitle(title)
    }

    static func text(_ events: [LabEvent]) -> String {
        events.map { String(format: "%8.2f", Double($0.ms) / 1000) + " L\($0.level) \($0.stage)" + ($0.part.map { " p\($0)" } ?? "") + " \($0.text)" }
            .joined(separator: "\n")
    }
}

struct LabLogList: View {
    let events: [LabEvent]

    var body: some View {
        ForEach(events) { event in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%7.2f", Double(event.ms) / 1000)).foregroundStyle(.secondary)
                Text(event.stage).foregroundStyle(event.level == 1 ? .primary : .secondary)
                Text(event.text)
            }
            .font(.caption2.monospaced())
            .fontWeight(event.level == 1 ? .semibold : .regular)
            .textSelection(.enabled)
        }
    }
}

struct LabValue: View {
    let name: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).font(.callout.monospacedDigit())
        }
    }
}
