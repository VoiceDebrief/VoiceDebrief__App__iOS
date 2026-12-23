import SwiftUI
import UIKit

/// The agents working for you: how many, doing what, waiting for what, and a conversation with each
/// (the owner, 14 November 2026). Drawn from a report the conductor writes into a vault of yours. Made
/// for a wide screen: the list on the left, the agent and its conversation on the right.
struct AgentsView: View {
    let book: VaultBook
    private let desk = AgentsDesk.shared
    @State private var selected: String?
    /// What is typed to each agent, kept while the page is open, whatever happens to the conversation's view.
    @State private var drafts = AgentDrafts()
    @State private var sharing = false
    /// The shared vault opened in the web Vault: the chat and mock-ups that change without a build.
    @State private var workbench: SavedVault?
    @State private var said: String?
    /// The vault last given to Claude, so the button says so and is not pressed again by mistake.
    @AppStorage("vd.agentsGiven") private var given: String?

    private var vault: SavedVault? { book.vaults.first { $0.id == desk.vaultId } }

    /// A page inside Settings, so it has no split view of its own (that would put a second bar and back button
    /// above it). The list and one agent side by side where there is room.
    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width >= 760 {
                HStack(spacing: 0) {
                    list.frame(width: 340)
                    Divider()
                    agentPane(selected)
                        .environment(\.isColumn, true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                list.navigationDestination(item: $selected) { id in agentPane(id) }
            }
        }
        .navigationTitle("Agents")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button { Task { await desk.refresh(book: book) } } label: { Label("Refresh", systemImage: "arrow.clockwise") } }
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

    private var list: some View {
        List {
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
                        Button { selected = agent.id } label: {
                            AgentRow(agent: agent).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(selected == agent.id ? Color.accentColor.opacity(0.16) : nil)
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
        .refreshable { await desk.refresh(book: book) }
    }

    /// The chosen agent, or the overview picture, or what to do first.
    @ViewBuilder
    private func agentPane(_ id: String?) -> some View {
        if let id, desk.report?.agents.contains(where: { $0.id == id }) == true {
            AgentConversation(id: id, drafts: drafts)
                .id(id)
                .toolbar {
                    // Back to the overview picture (the owner: "how do I close that and go back?").
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { selected = nil } label: { Label("Overview", systemImage: "square.grid.2x2") }
                    }
                }
        } else if let picture = desk.picture, let image = UIImage(data: picture) {
            ScrollView { Image(uiImage: image).resizable().scaledToFit().padding() }
        } else {
            ContentUnavailableView("Your agents show up here", systemImage: "person.3",
                                   description: Text(desk.report == nil
                                       ? "Finish the three steps in the list. Then pick an agent to see what it is doing, what it waits for, and to write to it."
                                       : "Pick an agent in the list to see what it is doing, what it waits for, and to write to it."))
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

    /// The three steps, each ticked when done; only the step you are on shows its control. The whole setup
    /// goes away once the first report has arrived (the list of agents replaces it).
    @ViewBuilder
    private var setup: some View {
        let writable = book.vaults.filter { $0.canWrite }
        let haveVault = vault != nil
        let handedOver = haveVault && given == vault?.id
        VStack(alignment: .leading, spacing: 14) {
            Text("Agents are helpers, like Claude, that work for you and report back here.")
                .font(.callout.weight(.semibold))
            step(done: haveVault, title: "Choose a vault for the reports") {
                if writable.isEmpty {
                    Text("A vault is a private, encrypted folder. Claude writes its reports into one of yours.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        Task {
                            await book.create(name: "Agents")
                            if let made = book.vaults.last(where: { $0.canWrite }) { desk.vaultId = made.id }
                        }
                    } label: {
                        Label("Create a vault", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(book.busy != nil)
                } else {
                    Picker("Vault", selection: Binding(get: { desk.vaultId }, set: { desk.vaultId = $0 })) {
                        Text("Choose a vault").tag("")
                        ForEach(writable) { v in Text(v.name).tag(v.id) }
                    }
                }
            }
            if let vault, vault.remoteId == nil, !handedOver {
                Label("This vault is only on this device. Back it up to a server in Settings, Vaults, so Claude can read it.",
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            step(done: handedOver, title: "Give it to Claude (developer)") {
                Text("Its key is sealed on this device to Claude's key. Only Claude can open it; the server can't read it.")
                    .font(.footnote).foregroundStyle(.secondary)
                if haveVault {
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
                            if sharing { ProgressView().controlSize(.small) } else { Image(systemName: "paperplane.fill") }
                            Text(sharing ? "Sending, sealed to Claude's key" : "Give this vault to Claude")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(sharing)
                }
            }
            if handedOver {
                // A status, not a greyed-out button.
                Label("Given to Claude. The first report arrives in a few minutes.", systemImage: "checkmark.seal.fill")
                    .font(.footnote).foregroundStyle(.green)
            }
            step(done: false, title: "The first report arrives") {
                Text("Pull down to refresh. Nothing here is invented by the app.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let said { Text(said).font(.footnote).foregroundStyle(.red) }
        }
        .font(.callout)
    }

    /// One checklist row: a tick or an empty circle and the title; the body only while it is not done.
    @ViewBuilder
    private func step<Inner: View>(done: Bool, title: String, @ViewBuilder _ content: () -> Inner) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(title).font(.callout.weight(done ? .regular : .semibold))
                    .foregroundStyle(done ? .secondary : .primary)
            } icon: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? Color.green : Color.secondary)
            }
            if !done { content().padding(.leading, 28) }
        }
    }
}

/// What is typed to each agent and not yet sent.
@MainActor
@Observable
private final class AgentDrafts {
    var text: [String: String] = [:]
}

/// One agent: what it is, the conversation with it and the box to write to it. A view of its own, so that the
/// page pushed on a narrow screen follows what is typed and what arrives.
private struct AgentConversation: View {
    let id: String
    let drafts: AgentDrafts
    private var desk: AgentsDesk { AgentsDesk.shared }

    private var draft: Binding<String> {
        Binding(get: { drafts.text[id] ?? "" }, set: { drafts.text[id] = $0 })
    }

    var body: some View {
        if let report = desk.report, let agent = report.agents.first(where: { $0.id == id }) {
            conversation(agent, report: report)
        }
    }

    private func conversation(_ agent: AgentsReport.Agent, report: AgentsReport) -> some View {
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
                    TextField(agent.lane == nil ? "Message (passed on by the conductor)" : "Message", text: draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .voiceInput(draft)
                    Button {
                        let text = draft.wrappedValue
                        draft.wrappedValue = ""
                        Task { await desk.send(text, to: agent) }
                    } label: { Image(systemName: "paperplane.fill") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty || desk.sending)
                }
                .padding()
                .background(.bar)
            }
            .columnTitle(agent.name)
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
