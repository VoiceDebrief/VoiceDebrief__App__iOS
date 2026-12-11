import SwiftUI
import UIKit

/// The agents working for you: how many, doing what, waiting for what, and a conversation with each
/// (the owner, 14 November 2026). Drawn from a report the conductor writes into a vault of yours. Made
/// for a wide screen: the list on the left, the agent and its conversation on the right.
struct AgentsView: View {
    let book: VaultBook
    private let desk = AgentsDesk.shared
    @State private var selected: String?
    @State private var draft = ""
    @State private var sharing = false
    /// The shared vault opened in the web Vault: the chat and mock-ups that change without a build.
    @State private var workbench: SavedVault?
    @State private var said: String?
    /// The vault last given to Claude, so the button says so and is not pressed again by mistake.
    @AppStorage("vd.agentsGiven") private var given: String?

    private var vault: SavedVault? { book.vaults.first { $0.id == desk.vaultId } }

    var body: some View {
        NavigationSplitView {
            List(selection: $selected) {
                Section {
                    overview
                    if let v = book.vaults.first(where: { $0.id == desk.vaultId }), desk.report != nil {
                        Button { workbench = v } label: { Label("Open the workbench", systemImage: "rectangle.and.pencil.and.ellipsis") }
                    }
                    if selected != nil, desk.picture != nil {
                        Button { selected = nil } label: { Label("Show the overview", systemImage: "square.grid.2x2") }
                    }
                }
                if let report = desk.report {
                    Section("Agents") {
                        ForEach(report.agents) { agent in
                            AgentRow(agent: agent).tag(agent.id)
                        }
                    }
                } else if desk.loading || (!desk.vaultId.isEmpty && desk.loadedAt == nil) {
                    // A vault was given before: read it, rather than show the setup again (the owner saw
                    // "Give this vault to Claude" again after choosing his vault, 15 November 2026).
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading the report from \(vault?.name ?? "your vault")").font(.callout)
                        }
                    }
                } else {
                    Section { setup }
                }
            }
            .navigationTitle("Agents")
            .refreshable { await desk.refresh(book: book) }
            .toolbar {
                ToolbarItem { Button { Task { await desk.refresh(book: book) } } label: { Label("Refresh", systemImage: "arrow.clockwise") } }
            }
        } detail: {
            if let report = desk.report, let id = selected, let agent = report.agents.first(where: { $0.id == id }) {
                detail(agent, report: report)
                    .toolbar {
                        // Back to the overview picture (the owner: "how do I close that and go back?").
                        ToolbarItem(placement: .topBarLeading) {
                            Button { selected = nil } label: { Label("Overview", systemImage: "square.grid.2x2") }
                        }
                    }
            } else if let picture = desk.picture, let image = UIImage(data: picture) {
                ScrollView { Image(uiImage: image).resizable().scaledToFit().padding() }
                    .navigationTitle("Overview")
            } else {
                ContentUnavailableView("Pick an agent", systemImage: "person.3", description: Text("Its work, what it is waiting for, and your conversation with it."))
            }
        }
        .task { await desk.refresh(book: book) }
        // The whole screen, not a pop-up (the owner: "use as much of the screen as possible").
        .fullScreenCover(item: $workbench) { v in WebVaultScreen(book: book, vault: v) }
        .task {
            // While you are here, look for news every two minutes.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                await desk.refresh(book: book)
            }
        }
    }

    @ViewBuilder
    private var overview: some View {
        if let report = desk.report {
            let c = report.counts
            HStack(spacing: 16) {
                count(c.working, "working", .green)
                count(c.waiting, "waiting", .orange)
                count(c.idle, "idle", .secondary)
            }
            Text("Report from \(report.conductor), \(report.made.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let problem = desk.problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
    }

    private func count(_ n: Int, _ label: String, _ color: Color) -> some View {
        VStack {
            Text("\(n)").font(.title.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connect your agents").font(.headline)
            Text("1. Choose a vault of yours that is on a server (or create one on the Vaults tab and push it).")
            Picker("Vault", selection: Binding(get: { desk.vaultId }, set: { desk.vaultId = $0 })) {
                Text("None").tag("")
                ForEach(book.vaults.filter { $0.canWrite }) { v in Text(v.name).tag(v.id) }
            }
            if book.vaults.filter({ $0.canWrite }).isEmpty {
                Text("You have no vault you can write to yet: create one on the Vaults tab first.")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Text("2. Give it to Claude (developer). Its key is sealed on this device to Claude's key. Only Claude can open it. The server can't read it.")
            // One clear button, a visible "sending", and an unmissable result (the owner tapped four times
            // because nothing showed that it had gone).
            Button {
                guard let vault else { return }
                Task {
                    sharing = true
                    defer { sharing = false }
                    do { try await desk.shareVault(vault); given = vault.id; said = nil }
                    catch { said = "Not sent: \(error.localizedDescription)" }
                }
            } label: {
                HStack(spacing: 8) {
                    if sharing { ProgressView().controlSize(.small) }
                    else { Image(systemName: given == vault?.id ? "checkmark.circle.fill" : "paperplane.fill") }
                    Text(sharing ? "Sending, sealed to Claude's key" : given == vault?.id ? "Given to Claude" : "Give this vault to Claude (developer)")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(vault == nil || sharing || given == vault?.id)
            if given != nil, given == vault?.id {
                Label("Sent. Claude has the key, sealed to its key; the first report and its replies arrive in this vault in a few minutes. Pull to refresh.", systemImage: "checkmark.seal.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.green)
            }
            Text("3. Pull to refresh. The report appears here; nothing is invented by the app.")
            if let said { Text(said).font(.footnote).foregroundStyle(.red) }
        }
        .font(.callout)
    }

    private func detail(_ agent: AgentsReport.Agent, report: AgentsReport) -> some View {
        VStack(spacing: 0) {
            List {
                Section {
                    SendRoute(from: MyLook.shared.subject(id: "me"), to: [AvatarSubject(agent: agent)], size: 52)
                        .padding(.vertical, DS.Space.xs)
                }
                Section {
                    LabeledContent("Role", value: agent.role)
                    LabeledContent("Status", value: agent.status)
                    Text(agent.doing)
                    if let waiting = agent.waitingFor { Label("Waiting for: \(waiting)", systemImage: "hourglass").foregroundStyle(.orange) }
                    if let last = agent.lastActive { LabeledContent("Last active", value: last.formatted(date: .abbreviated, time: .shortened)) }
                    let related = report.links.filter { $0.from == agent.id || $0.to == agent.id }
                    ForEach(Array(related.enumerated()), id: \.offset) { _, link in
                        Text("\(link.from == agent.id ? "→" : "←") \(link.from == agent.id ? link.to : link.from): \(link.label)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Conversation, newest first") {
                    let messages = desk.conversation(with: agent.id)
                    if messages.isEmpty { Text("No messages yet.").foregroundStyle(.secondary) }
                    ForEach(messages) { m in
                        HStack {
                            if m.from == "you" { Spacer(minLength: 40) }
                            VStack(alignment: .leading, spacing: 4) {
                                if let quote = m.quote, !quote.isEmpty {
                                    // What you said, then the answer (the owner: "also show my message").
                                    Text("You: \u{201C}\(quote)\u{201D}")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .padding(8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                                }
                                Text(m.text)
                                Text(m.at.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(m.from == "you" ? Color.accentColor.opacity(0.15) : Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                            if m.from != "you" { Spacer(minLength: 40) }
                        }
                        .listRowSeparator(.hidden)
                    }
                }
            }
            HStack {
                TextField(agent.lane == nil ? "Message (passed on by the conductor)" : "Message", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .voiceInput($draft)
                Button {
                    let text = draft
                    draft = ""
                    Task { await desk.send(text, to: agent) }
                } label: { Image(systemName: "paperplane.fill") }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || desk.sending)
            }
            .padding()
            .background(.bar)
        }
        .navigationTitle(agent.name)
    }
}

private struct AgentRow: View {
    let agent: AgentsReport.Agent
    var body: some View {
        HStack(spacing: 10) {
            AvatarView(AvatarSubject(agent: agent), size: 44)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(color).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).lineLimit(1)
                Text(agent.doing).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
    private var color: Color {
        switch agent.status {
        case "working": return DS.Palette.green
        case "waiting", "blocked": return DS.Palette.amber
        default: return .secondary
        }
    }
}
