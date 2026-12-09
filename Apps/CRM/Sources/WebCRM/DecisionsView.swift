import SGitPeople
import SwiftUI
import UIKit

/// Decisions from a CRM vault in the web CRM's layout (crm.decision/1): each with a big button per answer, the
/// context and the graph needed to decide (Dinis Cruz, 1 December 2026: "a big yes and a big no ... and all the
/// context that I need and the graph that I need"). Answering writes what the web CRM's answerFiles writes.
struct DecisionsView: View {
    let team: TeamVault
    @AppStorage("crm.myName") private var myName = ""
    @State private var keyText = ""
    @State private var scanning = false
    @State private var problem: String?
    @State private var token = ""

    var body: some View {
        Group {
            if team.vaultID == nil && !team.madeUp {
                setup
            } else {
                list
            }
        }
        .navigationTitle("Decisions")
        .task { if team.vaultID == nil && !team.madeUp && team.hasSavedKey { await run { try await team.openSaved() } } }
        .sheet(isPresented: $scanning) {
            QRScanner { text in keyText = text; scanning = false }.ignoresSafeArea()
        }
    }

    private func run(_ work: () async throws -> Void) async {
        do { try await work(); problem = nil } catch { problem = error.localizedDescription }
    }

    private var setup: some View {
        Form {
            Section {
                Text("Open the CRM vault whose decisions you answer. Its key comes from the person who holds it, as a QR picture you scan.")
                TextField("Vault key", text: $keyText, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().font(.footnote.monospaced())
                HStack {
                    Button("Paste", systemImage: "doc.on.clipboard") { if let t = UIPasteboard.general.string { keyText = t } }
                    if QRScanner.canScan { Spacer(); Button("Scan a QR code", systemImage: "qrcode.viewfinder") { scanning = true } }
                    Spacer()
                    Button("Open") { Task { await run { try await team.open(keyText: keyText) } } }
                        .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty || team.loading)
                }
                .buttonStyle(.borderless)
                if team.loading { ProgressView() }
                if let problem { Text(problem).foregroundStyle(.red) }
            } header: {
                Text("A CRM vault")
            } footer: {
                Text("The key stays in this device's Keychain. Agents never see it.")
            }
            Section {
                Button("Try a made-up decision", systemImage: "theatermasks") { team.openMadeUp() }
            } footer: {
                Text("From the web CRM's demo: an invented company and people. Your answer is kept on this screen only.")
            }
        }
    }

    private var list: some View {
        List {
            Section {
                if team.madeUp { Label("Made-up decision: nothing is written", systemImage: "theatermasks").foregroundStyle(.orange) }
                else if let id = team.vaultID {
                    LabeledContent("Vault", value: id).font(.footnote.monospaced())
                    if team.crm.synthetic { Label("This vault holds made-up data", systemImage: "theatermasks").font(.footnote) }
                    if !team.canWrite { Label("Read only: this key cannot answer", systemImage: "lock").font(.footnote) }
                    if team.canWrite && !team.hasToken {
                        SecureField("Vault server access token", text: $token)
                        Button("Save the token") { team.setToken(token); token = "" }.disabled(token.isEmpty)
                        Text("The vault server takes answers only with its access token, from the person who runs it.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
                ForEach(team.crm.stageProblems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red) }
            }
            let layout = CRMLayout.make(crm: team.crm, fingerprint: team.deviceFingerprint)
            Section {
                ForEach(layout.main) { section in sectionRow(section) }
                if !layout.more.isEmpty {
                    DisclosureGroup("More") { ForEach(layout.more) { section in sectionRow(section) } }
                }
            } header: {
                Text(layout.person == nil ? "Sections" : "Your sections")
            } footer: {
                Text(layout.fromFile ? "As your own layout in this vault sets them." : "The \(layout.profile) layout, until you have a layout file of your own.")
            }
            Section {
                NavigationLink { DeviceKeyView(team: team) } label: { Label("This device's key", systemImage: "iphone.gen3") }
                NavigationLink { CRMHandshakeView(team: team) } label: { Label("Get a vault by QR", systemImage: "qrcode") }
            } footer: {
                Text(layout.person == nil ? "Add this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone") to your record so the CRM knows it's you: open You on a browser you already use, then scan this device's QR." : "This device is on your record.")
            }
            if layout.feature("ask") {
                Section {
                    NavigationLink { CRMAskView(team: team) } label: { Label("Ask the CRM (Apple Intelligence, on this device)", systemImage: "sparkles") }
                }
            }
            if team.decisions.isEmpty {
                Text("No decisions in this vault.").foregroundStyle(.secondary)
            }
            ForEach(team.decisions, id: \.decisionKey) { d in
                NavigationLink {
                    DecisionDetail(team: team, org: d.decisionKey, myName: $myName)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(d["question"]?.string ?? "").font(.headline)
                        HStack {
                            if let answer = d.answerLabel { Label(answer, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                            else { Label("Waiting for you", systemImage: "hand.raised.fill").foregroundStyle(.orange) }
                            Spacer()
                            if let due = d["due"]?.string { Text("by \(due)").foregroundStyle(.secondary) }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .refreshable { await run { try await team.reload() } }
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button(team.madeUp ? "Close the made-up decision" : "Forget this vault on this device", role: .destructive) { team.forget() }
            }
        }
    }
}

struct DecisionDetail: View {
    let team: TeamVault
    let org: String
    @Binding var myName: String
    @State private var chosen: OrderedJSON?
    @State private var note = ""
    @State private var saving = false
    @State private var problem: String?

    private var decision: OrderedJSON? { team.crm.decision(for: org) }

    var body: some View {
        ScrollView {
            if let d = decision {
                VStack(alignment: .leading, spacing: 18) {
                    Text(d["question"]?.string ?? "").font(.title2.bold())
                    if let graph = team.crm.decisionGraph(org: org) { GraphView(graph: graph) }
                    if let answer = d["answer"], answer != .null {
                        answered(d, answer)
                    } else {
                        buttons(d)
                    }
                    if let why = d["why"]?.string {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(recommendedLabel(d).map { "Recommended: \($0)" } ?? "Why").font(.headline)
                            Text(why)
                        }
                    }
                    if let context = d["context"]?.array, !context.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Context").font(.headline)
                            ForEach(Array(context.compactMap(\.string).enumerated()), id: \.offset) { _, line in
                                Label(line, systemImage: "circle.fill").labelStyle(Bullet())
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let by = d["asked_by"]?.string { Text("Asked by \(by)\(d["asked_at"]?.string.map { ", \($0)" } ?? "")") }
                        if let due = d["due"]?.string { Text("Due \(due)") }
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                    let problems = team.crm.checkDecision(d)
                    if !problems.isEmpty { Text(problems.joined(separator: "\n")).font(.footnote).foregroundStyle(.red) }
                }
                .padding()
            } else {
                ContentUnavailableView("No such decision", systemImage: "questionmark")
            }
        }
        .navigationTitle(team.crm.decisionGraph(org: org)?.name ?? org)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { chosen.map(Choice.init) }, set: { chosen = $0?.option })) { choice in
            NavigationStack { confirm(choice.option) }.presentationDetents([.medium])
        }
    }

    private func recommendedLabel(_ d: OrderedJSON) -> String? {
        guard let r = d["recommendation"]?.string else { return nil }
        return (d["options"]?.array ?? []).first { $0["id"]?.string == r }?["label"]?.string
    }

    @ViewBuilder
    private func buttons(_ d: OrderedJSON) -> some View {
        VStack(spacing: 12) {
            if WebCRM.isTaskDecision(d) {
                Label("A decision about a task: answer it on the web CRM for now.", systemImage: "info.circle").font(.footnote)
            }
            ForEach(Array((d["options"]?.array ?? []).enumerated()), id: \.offset) { _, o in
                let id = o["id"]?.string ?? ""
                Button { chosen = o } label: {
                    VStack(spacing: 4) {
                        Text(o["label"]?.string ?? id).font(.title3.bold())
                        if let then = o["then"]?.string { Text(then).font(.footnote) }
                        if d["recommendation"]?.string == id { Text("Recommended").font(.caption2.bold()) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .padding(.horizontal)
                }
                .buttonStyle(.borderedProminent)
                .tint(id == "yes" ? .green : id == "no" ? .red : .gray)
                .disabled(!team.canWrite || WebCRM.isTaskDecision(d) || !team.crm.stageProblems.isEmpty)
            }
        }
    }

    private func answered(_ d: OrderedJSON, _ answer: OrderedJSON) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Answered: \(d.answerLabel ?? "")", systemImage: "checkmark.seal.fill").font(.title3.bold()).foregroundStyle(.green)
            Text("By \(answer["by"]?.string ?? "?") at \(answer["at"]?.string ?? "?")").font(.footnote)
            if let n = answer["note"]?.string { Text(n).font(.footnote) }
        }
    }

    private func confirm(_ option: OrderedJSON) -> some View {
        Form {
            Section {
                Text(option["label"]?.string ?? "").font(.title3.bold())
                if let then = option["then"]?.string { Text("Then: \(then)") }
            }
            Section("Your name, as the CRM shows it") { TextField("Name", text: $myName) }
            Section("A note (optional)") { TextField("Note", text: $note, axis: .vertical) }
            if let problem { Text(problem).foregroundStyle(.red) }
        }
        .navigationTitle("Answer")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Not yet") { chosen = nil } }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving" : "Answer") {
                    Task {
                        saving = true
                        defer { saving = false }
                        do {
                            try await team.answer(org: org, option: option["id"]?.string ?? "", note: note, by: myName.trimmingCharacters(in: .whitespaces))
                            chosen = nil
                            problem = nil
                        } catch { problem = error.localizedDescription }
                    }
                }
                .disabled(saving || myName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

/// One section: Decisions is this screen; the others open the web CRM at that section.
@ViewBuilder
private func sectionRow(_ section: CRMLayout.Section) -> some View {
    if section.native {
        Label(section.title, systemImage: "hand.raised.square").foregroundStyle(.primary)
    } else {
        Link(destination: section.webURL) {
            Label("On the web: \(section.title)", systemImage: "safari")
        }
    }
}

private struct Choice: Identifiable {
    let option: OrderedJSON
    var id: String { option["id"]?.string ?? "" }
}

private struct Bullet: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•"); configuration.title }
    }
}

/// The decision in the middle, its owner above, and the people it blocks below.
struct GraphView: View {
    let graph: WebCRM.Graph

    var body: some View {
        VStack(spacing: 8) {
            if let owner = graph.owner { chip(owner, "person.fill", .blue); arrow }
            chip(graph.name, graph.answered ? "checkmark.seal.fill" : "questionmark.diamond.fill", graph.answered ? .green : .orange)
            if !graph.blocks.isEmpty {
                arrow
                Text("Waiting on it").font(.caption2).foregroundStyle(.secondary)
                FlowRow(people: graph.blocks)
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var arrow: some View { Image(systemName: "arrow.down").foregroundStyle(.secondary) }

    private func chip(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label(text, systemImage: symbol).font(.subheadline.bold()).padding(.horizontal, 10).padding(.vertical, 6)
            .background(color.opacity(0.15), in: Capsule())
    }

    private struct FlowRow: View {
        let people: [WebCRM.GraphPerson]
        var body: some View {
            ViewThatFits {
                HStack { ForEach(people, id: \.id) { p in item(p) } }
                VStack { ForEach(people, id: \.id) { p in item(p) } }
            }
        }
        private func item(_ p: WebCRM.GraphPerson) -> some View {
            Label(p.name, systemImage: p.type == "agent" ? "cpu" : p.type == "team" ? "person.2.fill" : "person")
                .font(.caption).padding(.horizontal, 8).padding(.vertical, 4).background(.gray.opacity(0.15), in: Capsule())
        }
    }
}

extension OrderedJSON {
    var orgID: String { self["org"]?.string ?? "" }
    /// The company or task a decision is about: its file name under crm/decisions/.
    var decisionKey: String { WebCRM.key(of: self) ?? "" }

    /// The label of the option a decision was answered with.
    var answerLabel: String? {
        guard let a = self["answer"], a != .null, let option = a["option"]?.string else { return nil }
        return (self["options"]?.array ?? []).first { $0["id"]?.string == option }?["label"]?.string ?? option
    }
}

/// This device's signing key, as a fingerprint and a QR code, so a person can add it to their own record
/// (people/<id>.json keys[], kind "ios") from a browser already in the vault. Nothing is written from here.
struct DeviceKeyView: View {
    let team: TeamVault
    @AppStorage("crm.myName") private var myName = ""

    private var label: String {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let name = myName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "SGit CRM on an \(device)" : "\(name)'s \(device)"
    }

    var body: some View {
        List {
            if let fp = team.deviceFingerprint {
                Section {
                    if let text = team.deviceQRText(label: label), let image = PeopleQR.image(text) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                            .frame(maxWidth: 280).frame(maxWidth: .infinity)
                    }
                    Text(fp).font(.body.monospaced()).textSelection(.enabled)
                } footer: {
                    Text("The QR holds this device's public signing key and its fingerprint, labelled \(label): safe to show. Hand it over only as this QR picture (Dinis Cruz, 1 December 2026); the fingerprint is here to check by eye. The private key never leaves this device's Keychain.")
                }
            } else {
                Text("This device has no signing key yet.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("This device's key")
    }
}
