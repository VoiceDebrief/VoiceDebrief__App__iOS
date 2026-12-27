import SwiftUI

/// What this device reports about Apple's models. This is the evidence for the plan's quality
/// spike: which languages exist, whether the model is there, how long each step took.
struct DiagnosticsView: View {
    let session: DebriefSession
    @State private var report: Diagnostics?
    @Environment(\.features) private var features

    var body: some View {
        Group {
            List {
                if let report {
                    Section("This device") {
                        LabeledContent("App", value: report.appVersion)
                        LabeledContent("System", value: report.system)
                        LabeledContent("Machine", value: report.machine)
                    }
                    Section("Apple's speech model") {
                        LabeledContent("Available", value: report.speechAvailable ? "Yes" : "No")
                        LabeledContent("Languages", value: "\(report.speechSupportedLocales.count)")
                        LabeledContent("Portuguese", value: list(report.speechSupportedLocales.filter { $0.hasPrefix("pt") }))
                        LabeledContent("English", value: list(report.speechSupportedLocales.filter { $0.hasPrefix("en") }))
                        LabeledContent("On this device now", value: list(report.speechInstalledLocales))
                    }
                    Section("Apple's language model") {
                        LabeledContent("Status", value: report.modelStatus)
                        LabeledContent("Context", value: report.modelContextSize.map { "\($0) tokens" } ?? "Not known")
                        LabeledContent("Languages", value: list(report.modelLanguages))
                    }
                    LocalModelSection(report: report, refresh: refresh)
                    Section {
                        ShareLink(item: report.json) {
                            Label("Share this report", systemImage: "square.and.arrow.up")
                        }
                    } footer: {
                        Text("The report holds the facts above and how the last run went: timings and sizes, never the words of a transcript or debrief.")
                    }
                } else {
                    ProgressView()
                }
                if features.shows(.claude), let lane = DeveloperLane.builtIn {
                    Section {
                        LabeledContent("Vault", value: lane.vault)
                        LabeledContent("Key", value: lane.fingerprint)
                    } header: {
                        Text("The developer's lane in this test build")
                    } footer: {
                        Text("An inbox only the developer's key opens. It receives notes for Claude (developer) with their audio, words, debrief and clean text, pictures and lines you send with them, messages and decisions for agents that go through Claude, the key of a vault you give to Claude, and what you send from Your activity. It cannot be changed here. To send to someone else, add them under Settings, Contacts.")
                    }
                }
            }
            .readableWidth()
            .navigationTitle("Diagnostics")
            .task(id: session.run) { await refresh() }
        }
    }

    private func refresh() async {
        report = await Diagnostics.gather(lastRun: session.run)
    }

    private func list(_ items: [String]) -> String {
        items.isEmpty ? "None" : items.joined(separator: ", ")
    }
}

/// The local model spike (issue 054): which model a debrief would use here, the device's memory, the
/// download, and two test runs on invented notes that give load time, speed and memory without a recording.
private struct LocalModelSection: View {
    let report: Diagnostics
    let refresh: () async -> Void
    @State private var hub = LocalModelHub.shared
    @State private var confirmDelete = false

    var body: some View {
        Section {
            LabeledContent("Debrief uses", value: report.debriefTier)
            Text(report.debriefTierReason).font(.footnote).foregroundStyle(.secondary)
            LabeledContent("Memory (RAM)", value: ByteSize.text(report.physicalMemoryBytes))
            LabeledContent("Free for this app", value: report.availableMemoryBytes.map { ByteSize.text(Int64($0)) } ?? "Not known")
            LabeledContent("App is using", value: report.footprintBytes.map { ByteSize.text(Int64($0)) } ?? "Not known")
        } header: {
            Text("Debrief model")
        }
        Section {
            LabeledContent("Model", value: LocalModelFacts.displayName)
            LabeledContent("Status", value: hub.statusText)
            if let revision = hub.revision {
                LabeledContent("Revision", value: String(revision.prefix(10)))
            }
            switch hub.state {
            case .absent, .failed:
                Button {
                    hub.download()
                } label: {
                    Label("Download the local model (about 1 GB)", systemImage: "arrow.down.circle")
                }
            case .downloading(let done, let total):
                ProgressView(value: total > 0 ? Double(done) / Double(total) : 0)
                Button("Cancel download", role: .cancel) { hub.cancelDownload() }
            case .downloaded:
                Button {
                    Task { await hub.runTest(portuguese: false); await refresh() }
                } label: {
                    Label("Test: debrief an invented English note", systemImage: "play.circle")
                }
                .disabled(hub.busy)
                Button {
                    Task { await hub.runTest(portuguese: true); await refresh() }
                } label: {
                    Label("Test: debrief an invented Portuguese note", systemImage: "play.circle")
                }
                .disabled(hub.busy)
                if hub.busy {
                    HStack { ProgressView(); Text("Working: the first run reads 1 GB from storage") }
                }
                Button("Delete the local model", role: .destructive) { confirmDelete = true }
                    .disabled(hub.busy)
            }
        } header: {
            Text("Local model (test)")
        } footer: {
            Text("For devices without Apple Intelligence. The model is downloaded from Hugging Face once, on your request, and then runs on this device: the local model does not send your notes anywhere. Keep the app open while it downloads. Debriefs use it only when Apple's model is not available.")
        }
        .confirmationDialog("Delete the local model?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete (frees about 1 GB)", role: .destructive) { hub.delete() }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("Debriefs on this device stop until it is downloaded again. Your notes are not touched.")
        }
        if let stats = hub.lastStats {
            Section("Last local run") {
                LabeledContent("Load time", value: String(format: "%.1f s", stats.loadSeconds))
                LabeledContent("Reading the prompt", value: String(format: "%ld tokens in %.1f s (%.0f tok/s)", stats.promptTokens, stats.promptSeconds, stats.promptTokensPerSecond))
                LabeledContent("Writing", value: String(format: "%ld tokens in %.1f s (%.1f tok/s)", stats.generatedTokens, stats.generateSeconds, stats.tokensPerSecond))
                LabeledContent("Peak model memory", value: ByteSize.text(Int64(stats.peakMLXBytes)))
                LabeledContent("App memory after", value: stats.footprintBytes.map { ByteSize.text(Int64($0)) } ?? "Not known")
            }
        }
        if let answer = hub.lastTestAnswer {
            Section("Test answer (invented note)") {
                Text(answer).font(.callout).textSelection(.enabled)
            }
        }
        if let error = hub.lastTestError {
            Section("Test failed") {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        }
    }
}
