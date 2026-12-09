import SGitPeople
import SwiftUI

/// POC 8: talk to an agent through its inbox. Messages are sealed on this phone to the agent's key (People) and
/// appended to its lane; only the agent can open them. Three things to send: a message, the last run's log
/// (telemetry), and the link of a file you choose to share.
struct LabAgentView: View {
    let people: PeopleModel
    @Bindable private var run = LabUploadRun.shared
    @State private var chosen: String?
    @State private var text = ""
    @State private var status: String?
    @State private var sending = false

    private var contacts: [Contact] { people.hub?.contacts.filter { $0.card.inbox != nil } ?? [] }
    private var contact: Contact? { contacts.first { $0.id == chosen } ?? contacts.first }

    var body: some View {
        List {
            if !people.hasIdentity {
                Section {
                    Text("Make your keys in People first, then add the agent's card there (scan its QR code or paste its text).")
                }
            } else if contacts.isEmpty {
                Section {
                    Text("No contact with an inbox yet. In People, add the agent's card (cl-1.ios.sgit's card was sent to you in its session).")
                }
            } else {
                Section {
                    Picker("To", selection: Binding(get: { contact?.id }, set: { chosen = $0 })) {
                        ForEach(contacts) { item in Text(item.name).tag(Optional(item.id)) }
                    }
                } footer: {
                    Text("Sealed to their key on this phone; the server holds only ciphertext. Send your own card from People once, so they can tell it is you.")
                }
                Section("Message") {
                    TextField("Write to the agent", text: $text, axis: .vertical)
                        .lineLimit(2...6)
                    Button("Send message") { send(text, what: "Message") { text = "" } }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                }
                Section {
                    Button("Send the last run's log") { send(run.telemetry(), what: "Run log") {} }
                        .disabled(run.events.isEmpty || sending)
                    Button("Send the last network test (POC 9)") { send(LabSpeedRun.shared.telemetry(), what: "Network test") {} }
                        .disabled(LabSpeedRun.shared.events.isEmpty || sending)
                    Button("Share the last sent file with the agent") {
                        if let shared = run.sharedFileText() { send(shared, what: "File link") {} }
                    }
                    .disabled(run.link == nil || sending)
                } header: {
                    Text("From POC 2 and POC 9")
                } footer: {
                    Text("The log has timings, sizes, hashes and requests; never a key or the access key. Sharing a file sends its link with the key, so the agent can download and decrypt it: only for files you choose.")
                }
            }
            if let status {
                Section { Text(status) }
            }
        }
        .navigationTitle("POC 8")
        .scrollDismissesKeyboard(.immediately)
    }

    private func send(_ body: String, what: String, then done: @escaping () -> Void) {
        guard let hub = people.hub, let contact else { return }
        sending = true
        status = "Sending…"
        Task {
            do {
                try await hub.sendText(body, to: contact)
                status = "\(what) sent to \(contact.name) (\(LabFormat.bytes(body.utf8.count)))"
                done()
            } catch {
                status = "Not sent: \(error.localizedDescription)"
            }
            sending = false
        }
    }
}

extension LabUploadRun {
    /// The run as one JSON text: what happened, every event, every part. No key and no access key.
    func telemetry() -> String {
        struct Report: Encodable {
            let type = "sgit.ai/lab/telemetry/v1"
            let app: String
            let file: String
            let fileBytes: Int
            let ciphertextBytes: Int
            let partBytes: Int
            let phase: String
            let transferId: String?
            let seconds: Double
            let mbps: Double
            let plaintextSHA256: String
            let ciphertextSHA256: String
            let aesSeconds: Double
            let verify: String?
            let parts: [LabPart]
            let events: [LabEvent]
        }
        let report = Report(app: "SGit Vaults \(AppInfo.shortVersion())", file: fileName, fileBytes: fileBytes,
                            ciphertextBytes: ciphertextBytes, partBytes: partBytes, phase: phase.rawValue,
                            transferId: transferId, seconds: elapsed, mbps: mbps, plaintextSHA256: plaintextSHA256,
                            ciphertextSHA256: ciphertextSHA256, aesSeconds: encryptSeconds, verify: verifyText,
                            parts: parts, events: Array(events.suffix(3000)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(report) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A file shared with the agent: its link (with the key), name, sizes and hashes.
    func sharedFileText() -> String? {
        guard let link else { return nil }
        let body: [String: Any] = [
            "type": "sgit.ai/lab/shared-file/v1", "link": link, "file": fileName, "file_bytes": fileBytes,
            "ciphertext_bytes": ciphertextBytes, "plaintext_sha256": plaintextSHA256, "transfer_id": transferId ?? "",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
