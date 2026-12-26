import SwiftUI
import UIKit

/// The live conversation with Claude, on the Live and updates page in Settings (the owner,
/// 15 November 2026: "when I send you a memo or a decision I should see it there, then your answer; a counter
/// of how many seconds passed; a regular check on the lane; a sense of movement; a timeline of each step, like
/// Chrome's"). Each memo sent to Claude is a card: its status, a clock running until the answer comes, the
/// answer (and a picture if one came with it), and the steps with how long each took. Clear hides what is done.
/// `ClaudePanesView` reads the agents vault every ten seconds while it is on screen.
struct LivePanel: View {
    let session: DebriefSession
    let book: VaultBook
    @AppStorage("vd.live.clearedAt") private var clearedAt: Double = 0
    /// Notes whose card was dismissed, by id, comma separated.
    @AppStorage("vd.live.dismissed") private var dismissedText = ""
    /// Shown as its own tab, so the panel's own heading is left out.
    var showsHeading = true
    @State private var expanded: Set<String> = []
    /// The memo whose full details are open.
    @State private var detail: Note?
    private var desk: AgentsDesk { AgentsDesk.shared }

    /// A contact that is Claude: the built-in developer lane, or a lane of the owner's own that a conductor
    /// gave only to them ("Claude (your lane)"), so its messages are known to be theirs.
    static func isClaude(_ name: String) -> Bool { name == RecipientStore.builtInName || name.hasPrefix("Claude") }

    /// Notes sent to Claude since the last Clear, and not dismissed, newest first. The side pane shows the
    /// Live tab only while this is not empty.
    static func threads(in notes: [Note], clearedAt: Double, dismissed: String) -> [Note] {
        let gone = Set(dismissed.split(separator: ",").map(String.init))
        return notes
            .filter { note in
                let toClaude = (note.sends ?? []).contains { isClaude($0.to) } || note.pendingSend.map { isClaude($0.name) } == true
                return toClaude && note.createdAt.timeIntervalSince1970 > clearedAt && !gone.contains(note.id)
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var threads: [Note] { Self.threads(in: session.store.notes, clearedAt: clearedAt, dismissed: dismissedText) }

    private func dismiss(_ note: Note) {
        dismissedText = (dismissedText.split(separator: ",").map(String.init) + [note.id]).suffix(200).joined(separator: ",")
    }

    private func replies(to note: Note) -> [AgentsReport.Message] {
        (desk.report?.messages ?? []).filter { $0.from != "you" && $0.replyTo == note.id }.sorted { $0.at < $1.at }
    }

    private func ack(for note: Note) -> Date? {
        desk.report?.acks?.first { $0.note == note.id }?.receivedAt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if showsHeading {
                    Label("Live with Claude", systemImage: "dot.radiowaves.left.and.right")
                        .font(.headline)
                }
                Spacer()
                if let check = desk.lastCheck, !desk.vaultId.isEmpty {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text(WaitText.checked(at: check.at, now: Date()))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Button("Dismiss all") { clearedAt = Date().timeIntervalSince1970 }
                    .font(.footnote)
                    .disabled(threads.isEmpty)
            }
            if threads.isEmpty {
                Text("Nothing is waiting. A note you send to Claude shows here until you dismiss it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(threads) { note in card(note) }
        }
        .sheet(item: $detail) { note in
            NavigationStack {
                LiveMemoDetail(note: note, picture: session.store.pictureURL(for: note.id),
                               answers: replies(to: note), steps: steps(note))
            }
            .presentationSizing(.page)
        }
    }

    // MARK: One memo

    private enum Status { case sending, sent, received, answered, failed }

    private func status(_ note: Note) -> Status {
        if !replies(to: note).isEmpty { return .answered }
        if ack(for: note) != nil { return .received }
        if note.sendProblem != nil { return .failed }
        if (note.sends ?? []).contains(where: { Self.isClaude($0.to) }) { return .sent }
        return .sending
    }

    private func sentAt(_ note: Note) -> Date? {
        note.sends?.last(where: { Self.isClaude($0.to) })?.at
    }

    @ViewBuilder private func card(_ note: Note) -> some View {
        let state = status(note)
        let answers = replies(to: note)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(note.title(using: GlossaryStore.shared.rules)).font(.callout.weight(.semibold)).lineLimit(2)
                Spacer()
                statusChip(state)
                Button { dismiss(note) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss this card")
            }
            // A fixed line, not a counter: when it went, and that nobody has read it yet, or how long the answer took.
            if let sent = sentAt(note) {
                let answeredAt = state == .answered ? answers.first.map { desk.seenAt[$0.id] ?? $0.at } : nil
                Text(WaitText.line(sent: sent, answeredAt: answeredAt, connected: !desk.vaultId.isEmpty))
                    .font(.caption)
                    .foregroundStyle(state == .answered ? .green : .secondary)
            }
            // Only when the sound was not fine, in words; the numbers are under Full details.
            if let line = MicrophoneSummary.line(note.run.microphoneCheck) {
                Label(line, systemImage: "mic.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            ForEach(answers) { reply in
                VStack(alignment: .leading, spacing: 6) {
                    Text(reply.text).font(.callout)
                    if let path = reply.image, let data = desk.images[path], let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(note.id) },
                                                set: { if $0 { expanded.insert(note.id) } else { expanded.remove(note.id) } })) {
                Waterfall(steps: steps(note))
            } label: {
                HStack {
                    Text("Timeline").font(.caption)
                    Spacer()
                    Button("Full details") { detail = note }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.snappy, value: answers.count)
    }

    private func statusChip(_ state: Status) -> some View {
        let look: (String, Color, String) = switch state {
        case .sending: ("Sending", .secondary, "arrow.up.circle")
        case .sent: ("Sent", .secondary, "paperplane.fill")
        case .received: ("Claude has it", .orange, "tray.and.arrow.down.fill")
        case .answered: ("Answered", .green, "checkmark.circle.fill")
        case .failed: ("Not sent", .red, "exclamationmark.triangle.fill")
        }
        return Label(look.0, systemImage: look.2)
            .font(.caption.weight(.semibold))
            .foregroundStyle(look.1)
            .symbolEffect(.pulse, isActive: state == .received)
    }

    /// The steps, each from its start to its end, from the moment recording began.
    private func steps(_ note: Note) -> [Waterfall.Step] {
        var out: [Waterfall.Step] = []
        let start = note.createdAt
        let recordEnd = start.addingTimeInterval(note.run.audioSeconds ?? 0)
        out.append(.init(name: "Recorded", from: start, to: recordEnd))
        let writing = note.run.steps.reduce(0) { $0 + $1.seconds }
        let writtenUp = recordEnd.addingTimeInterval(writing)
        out.append(.init(name: "Written up on the device", from: recordEnd, to: writtenUp))
        if let sent = sentAt(note) {
            out.append(.init(name: "Encrypted and sent", from: writtenUp, to: max(sent, writtenUp)))
            if let got = ack(for: note) {
                out.append(.init(name: "Reached Claude", from: sent, to: max(got, sent)))
                if let reply = replies(to: note).first {
                    out.append(.init(name: "Claude answered", from: got, to: max(reply.at, got)))
                    if let seen = desk.seenAt[reply.id] {
                        out.append(.init(name: "Shown here", from: reply.at, to: max(seen, reply.at)))
                    }
                }
            }
        }
        return out
    }
}

/// Steps drawn as bars along one time line, each with how long it took (like a browser's network timeline).
struct Waterfall: View {
    struct Step: Identifiable {
        let name: String
        let from: Date
        let to: Date
        var id: String { name }
        var seconds: TimeInterval { to.timeIntervalSince(from) }
    }
    let steps: [Step]

    var body: some View {
        let start = steps.map(\.from).min() ?? Date()
        let end = steps.map(\.to).max() ?? start
        let total = max(end.timeIntervalSince(start), 0.001)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(steps) { step in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(step.name).font(.caption2)
                        Spacer()
                        Text(Self.format(step.seconds)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    GeometryReader { proxy in
                        let x = proxy.size.width * step.from.timeIntervalSince(start) / total
                        let w = max(proxy.size.width * step.seconds / total, 2)
                        Capsule().fill(Color.accentColor.opacity(0.7))
                            .frame(width: w, height: 6)
                            .offset(x: x)
                    }
                    .frame(height: 6)
                }
            }
            Text("In all \(Self.format(total))").font(.caption2.weight(.semibold))
        }
        .padding(.top, 4)
    }

    static func format(_ s: TimeInterval) -> String {
        s < 1 ? String(format: "%.1fs", s) : s < 60 ? "\(Int(s.rounded()))s" : "\(Int(s) / 60)m \(Int(s) % 60)s"
    }
}

/// One memo in full (the owner, 16 November 2026: "click on that and see the full thing: my text, your answer,
/// my screenshot, all in one go... a little infographic that shows the sequence of events"): what you said,
/// the picture that went with it, Claude's answers with their pictures, the steps as a diagram and as bars.
struct LiveMemoDetail: View {
    let note: Note
    let picture: URL?
    let answers: [AgentsReport.Message]
    let steps: [Waterfall.Step]
    @Environment(\.dismiss) private var dismiss
    @State private var showingPicture = false
    private var desk: AgentsDesk { AgentsDesk.shared }

    private var words: String {
        note.shownWords(GlossaryStore.shared.rules).text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).foregroundStyle(.secondary)
                SequenceDiagram(steps: steps)
                section("What you said", symbol: "waveform") {
                    Text(words.isEmpty ? "No words were found in this recording." : words)
                        .font(.body).textSelection(.enabled)
                    if let check = note.run.microphoneCheck {
                        Label(check, systemImage: "mic").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let picture, let image = UIImage(contentsOfFile: picture.path) {
                    section("Your picture", symbol: "photo") {
                        Button { showingPicture = true } label: {
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(maxHeight: 420)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .fullScreenCover(isPresented: $showingPicture) { PicturePreview(image: image) }
                    }
                }
                section(answers.count > 1 ? "Claude's answers" : "Claude's answer", symbol: "bubble.left.fill") {
                    if answers.isEmpty {
                        Text("No answer yet.").foregroundStyle(.secondary)
                    }
                    ForEach(answers) { reply in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(reply.at.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            Text(reply.text).font(.body).textSelection(.enabled)
                            if let path = reply.image, let data = desk.images[path], let image = UIImage(data: data) {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                section("Timeline", symbol: "chart.bar.xaxis") { Waterfall(steps: steps) }
            }
            .padding(DS.Space.l)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(note.title(using: GlossaryStore.shared.rules))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Label(title, systemImage: symbol).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The sequence of events as a small diagram: one circle per step, joined by a line, with how long each took
/// written on the line between them, and the whole time at the end.
struct SequenceDiagram: View {
    let steps: [Waterfall.Step]

    private func symbol(_ name: String) -> String {
        switch name {
        case "Recorded": "mic.fill"
        case "Written up on the device": "text.alignleft"
        case "Encrypted and sent": "lock.fill"
        case "Reached Claude": "tray.and.arrow.down.fill"
        case "Claude answered": "bubble.left.fill"
        case "Shown here": "ipad"
        default: "circle.fill"
        }
    }

    var body: some View {
        let total = (steps.map(\.to).max() ?? Date()).timeIntervalSince(steps.map(\.from).min() ?? Date())
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().fill(Color.accentColor.opacity(0.15)).frame(width: 52, height: 52)
                                Image(systemName: symbol(step.name)).font(.title3).foregroundStyle(Color.accentColor)
                            }
                            Text(step.name).font(.caption2.weight(.semibold)).multilineTextAlignment(.center)
                                .frame(width: 96)
                            Text(Waterfall.format(step.seconds)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if index < steps.count - 1 {
                            Rectangle().fill(Color.accentColor.opacity(0.4)).frame(width: 28, height: 2).padding(.top, 25)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
                .contentMargins(.bottom, 0, for: .scrollContent)
            Text("From the first word to the answer on this screen: \(Waterfall.format(total))")
                .font(.subheadline.weight(.semibold))
        }
        .padding(DS.Space.m)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
