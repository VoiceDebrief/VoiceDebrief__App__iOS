import SwiftUI

/// What you have done in the app, kept on this device, and a button to send it to the developer.
struct ActivityView: View {
    private let log = UsageLog.shared
    @Environment(\.features) private var features
    @State private var sending = false
    @State private var said: String?
    /// The log as a text file, made when the screen opens and whenever the log grows, for the share sheet.
    @State private var shareFile: URL?

    var body: some View {
        List {
            SectionBannerRow(tab: .activity)
            Section {
                LabeledContent("Last used", value: log.lastUsed?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                LabeledContent("Events kept", value: "\(log.events.count)")
            } footer: {
                Text("Every screen you open and for how long, and the main things you do. Never the words of a note, a name or a key. Kept on this device until you send or clear it.")
            }
            Section("Screens") {
                ForEach(log.screens, id: \.name) { s in
                    LabeledContent(s.name, value: "\(s.count)× · \(Timecode.duration(seconds: s.seconds))")
                }
            }
            Section("Actions") {
                ForEach(log.actions, id: \.name) { a in
                    LabeledContent(a.name, value: "\(a.count)×")
                }
            }
            Section {
                if let shareFile {
                    ShareLink(item: shareFile) {
                        Label("Share logs", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("A text file of what the app did, with the time of each step, the app version and the device. Send it to whoever is checking the app, in Messages, Mail or anywhere the share sheet reaches. It holds no transcript, note text, audio, name or key.")
            }
            Section {
                if features.shows(.claude) {
                    Button {
                        Task { await send() }
                    } label: {
                        Label(sending ? "Sending" : "Send this to Claude (developer)", systemImage: "paperplane")
                    }
                    .disabled(sending || log.events.isEmpty || DeveloperLane.builtIn == nil)
                }
                if let said { Text(said).font(.footnote).foregroundStyle(.secondary) }
                Button("Clear", role: .destructive) { log.clear() }
            } footer: {
                if features.shows(.claude) {
                    Text("Encrypted on this device to the developer's key, like a note.")
                }
            }
        }
        .readableWidth()
        .navigationTitle("Your activity")
        .task(id: log.events.count) { shareFile = makeShareFile() }
    }

    private func makeShareFile() -> URL? {
        let text = log.text(app: AppInfo.versionLine(), device: Diagnostics.machineIdentifier(),
                            system: ProcessInfo.processInfo.operatingSystemVersionString)
        let url = FileManager.default.temporaryDirectory.appending(path: "VoiceDebrief-log.txt")
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }

    private func send() async {
        guard let lane = DeveloperLane.builtIn else { return }
        sending = true
        defer { sending = false }
        do {
            let body = try log.report(app: AppInfo.versionLine(), device: Diagnostics.machineIdentifier())
            let header = DeveloperLane.Header(kind: "voicedebrief/usage/v1", note: "usage-\(Int(Date().timeIntervalSince1970))", part: 1, of: 1,
                                              name: "usage.json", size: body.count, sha256: DeveloperLane.sha256Hex(body),
                                              app: AppInfo.versionLine(), sentAt: ISO8601DateFormatter().string(from: Date()))
            try await lane.send([try DeveloperLane.message(header: header, body: body)]) { _, _ in }
            said = "Sent \(log.events.count) events."
            UsageLog.shared.action("activity.send")
        } catch {
            said = "Not sent: \(error.localizedDescription)"
        }
    }
}
