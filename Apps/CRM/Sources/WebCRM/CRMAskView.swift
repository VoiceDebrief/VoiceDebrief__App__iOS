import SwiftUI

/// Ask the CRM, with Apple's on-device model. It greets the person when it opens, then answers one question at
/// a time; under each answer, every tool call it made and what the tool said. Nothing leaves the device.
struct CRMAskView: View {
    let team: TeamVault
    @AppStorage("crm.myName") private var myName = ""
    @State private var question = ""
    @State private var records: [CRMAskRecord] = []
    @State private var asking = false

    var body: some View {
        List {
            Section {
                Label("Apple's model, on this device. Nothing is sent anywhere, and it cannot change or answer anything.", systemImage: "lock.iphone")
                    .font(.footnote)
                if let why = CRMAsk.unavailable { Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            Section {
                TextField("Ask about the board, a company, a person or a decision", text: $question, axis: .vertical)
                    .onSubmit(send)
                Button(asking ? "Thinking" : "Ask", systemImage: "sparkles", action: send)
                    .disabled(asking || question.trimmingCharacters(in: .whitespaces).isEmpty || CRMAsk.unavailable != nil)
                ForEach(["What waits for me today?", "Which next steps are overdue?", "Who is at Proposal?"], id: \.self) { s in
                    Button(s) { question = s; send() }.font(.footnote).disabled(asking || CRMAsk.unavailable != nil)
                }
            }
            ForEach(Array(records.enumerated().reversed()), id: \.offset) { _, r in
                Section(r.question) {
                    if let problem = r.problem { Text(problem).foregroundStyle(.red) } else { Text(r.answer).textSelection(.enabled) }
                    if !r.calls.isEmpty {
                        let replayed = CRMAskToolbox(crm: team.crm).replay(r)
                        let changed = replayed.filter { !$0.same }.count
                        DisclosureGroup(changed == 0 ? "Replay: the CRM still says the same" : "Replay: \(changed) of \(replayed.count) call\(replayed.count == 1 ? "" : "s") would now say something else") {
                            ForEach(replayed) { x in
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("\(x.call.name)(\(x.call.arguments))", systemImage: x.same ? "equal.circle" : "arrow.triangle.2.circlepath")
                                        .font(.caption.monospaced().bold()).foregroundStyle(x.same ? Color.secondary : .orange)
                                    if !x.same { Text(x.result).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        .font(.footnote)
                    }
                    DisclosureGroup("\(r.calls.count) tool call\(r.calls.count == 1 ? "" : "s"), \(r.seconds.formatted(.number.precision(.fractionLength(1)))) s") {
                        ForEach(r.calls) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(c.name)(\(c.arguments))").font(.caption.monospaced().bold()).foregroundStyle(c.ok ? Color.primary : .orange)
                                Text(c.result).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.footnote)
                }
            }
        }
        .navigationTitle("Ask the CRM")
        .task {
            guard records.isEmpty, CRMAsk.unavailable == nil else { return }
            asking = true
            records.append(await CRMAsk.ask(CRMAsk.greeting(name: myName), crm: team.crm))
            asking = false
        }
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking else { return }
        question = ""
        asking = true
        Task {
            records.append(await CRMAsk.ask(q, crm: team.crm))
            asking = false
        }
    }
}
