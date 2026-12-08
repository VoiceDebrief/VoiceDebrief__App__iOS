import SwiftUI

/// POC 4: uploads that stopped with parts on the server, from their journals; resume sends only what is missing.
struct LabResumeView: View {
    let shelf: VaultShelf
    @State private var journals: [LabJournal] = []
    @State private var run = LabUploadRun.shared

    var body: some View {
        List {
            Section {
                Text("Pause a send in POC 2 with \"Pause, keep what is sent\": the parts already on the server stay there. Here it goes on from where it stopped: the file is encrypted again with the same key, so the bytes are the same, and only the missing parts are sent. Today the server's part URLs last an hour, so a resume must start within that hour.")
                    .font(.callout)
            }
            if run.running {
                Section {
                    Label("An upload is running: see POC 2 for its detail.", systemImage: "arrow.up.circle")
                    LabProgressBanner(run: run)
                }
            }
            Section("Uploads with a journal") {
                if journals.isEmpty { Text("None yet.").foregroundStyle(.secondary) }
                ForEach(journals, id: \.transferId) { journal in
                    row(journal)
                }
                .onDelete { offsets in
                    for index in offsets { journals[index].remove() }
                    reload()
                }
            }
        }
        .navigationTitle("POC 4")
        .onAppear { reload() }
        .onChange(of: run.phase) { _, _ in reload() }
    }

    private func reload() { journals = LabJournal.all() }

    @ViewBuilder private func row(_ journal: LabJournal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(journal.file).font(.headline)
            Text("\(journal.sentCount) of \(journal.parts.count) parts on the server · \(LabFormat.bytes(journal.fileBytes)) · started \(journal.started.formatted(date: .omitted, time: .shortened))")
                .font(.caption.monospacedDigit())
            ProgressView(value: Double(journal.sentCount), total: Double(max(journal.parts.count, 1)))
            Text(status(journal)).font(.caption).foregroundStyle(.secondary)
            if canResume(journal) {
                Button {
                    if let token = shelf.token { run.resume(journal, token: token) }
                } label: {
                    Label("Resume: send the \(journal.parts.count - journal.sentCount) missing parts", systemImage: "play.circle")
                }
                .disabled(run.running || shelf.token == nil)
            }
        }
        .padding(.vertical, 4)
    }

    private func status(_ journal: LabJournal) -> String {
        if journal.finished { return "Finished: every part was sent and the transfer completed." }
        guard journal.uploadId != nil else { return "Written by an older build: it cannot be resumed." }
        if journal.dropped == true { return "Stopped, and the parts were dropped on the server: it cannot be resumed. Swipe to delete." }
        guard let left = journal.urlSecondsLeft else { return "The part URLs' lifetime is unknown." }
        if left <= 60 { return "The part URLs have expired: resuming now needs the server to sign them again (asked of the SG/Send team). Swipe to delete." }
        return "\(journal.paused == true ? "Paused" : "Stopped part way") · part URLs expire in \(LabFormat.duration(left))"
    }

    private func canResume(_ journal: LabJournal) -> Bool {
        !journal.finished && journal.dropped != true && journal.uploadId != nil && (journal.urlSecondsLeft ?? 0) > 60
    }
}
