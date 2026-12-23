import SwiftUI
import UIKit

/// Talk to Claude, from anywhere in the app: tap, speak, tap, and it goes to Claude (developer), the
/// agent working on the app (the owner, 14 November 2026: "click on it, start talking, click on it, it
/// sends"). Saying "send this now", or pressing play/pause on headphones, also finishes it.
struct TalkButton: View {
    let session: DebriefSession
    var book: VaultBook? = nil
    /// True from Send until the confirmation has been shown: whoever shows this button keeps it until then.
    var confirming: Binding<Bool> = .constant(false)
    @AppStorage("vd.localeId") private var localeId = ""
    @AppStorage("vd.talking") private var talking = false
    @State private var showingMessages = false
    @State private var said: String?
    @State private var nothingToPaste = false
    @Environment(\.features) private var features
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    private var recordingHere: Bool { talking && session.recordingNote != nil }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if recordingHere { liveBanner.transition(.move(edge: .bottom).combined(with: .opacity)) }
            if let said {
                Text(said)
                    .font(.caption)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .transition(.opacity)
            }
            Button {
                Task { await tap() }
            } label: {
                Image(systemName: recordingHere ? "paperplane.fill" : "waveform.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(recordingHere ? Color.red : Color.accentColor, in: Circle())
                    .shadow(radius: 4, y: 2)
                    .symbolEffect(.pulse, isActive: recordingHere)
            }
            .buttonStyle(.plain)
            .disabled(localeId.isEmpty || (session.recordingNote != nil && !talking) || RecipientStore.shared.builtIn == nil
                      // Hidden: it can finish a recording that is running, and starts none.
                      || (!features.shows(.claude) && !recordingHere))
            .accessibilityLabel(recordingHere ? "Send to Claude" : "Talk to Claude")
            .contextMenu {
                if features.shows(.agents) {
                    Button("Messages to Claude", systemImage: "bubble.left.and.bubble.right") { showingMessages = true }
                }
            }
        }
        .padding(.trailing, 16)
        .padding(.bottom, TalkButtonPlace.bottomPadding(raised: !(widthClass == .regular && heightClass == .regular)))
        .animation(.snappy, value: recordingHere)
        .alert("There is no picture on the clipboard", isPresented: $nothingToPaste) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Take a screenshot, tap its preview, then Copy, and paste here.")
        }
        .onChange(of: session.finishRequests) { _, _ in
            // Asked again inside the task: windows share one session, and another may have finished it
            // already, when `tap` would start a new recording.
            if recordingHere { Task { if recordingHere { await tap() } } }
        }
        .sheet(isPresented: $showingMessages) {
            NavigationStack { MessagesToClaudeView(session: session, book: book) }
                .presentationSizing(.page)
        }
    }

    /// While talking to Claude from any screen: what is being heard, how long, the level, and how to send
    /// (the owner, 14 November 2026: "I need a visual clue, show me the text; it is fine to take more room").
    private var liveBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "circle.fill").foregroundStyle(.red).font(.caption)
                Text("Talking to Claude").font(.subheadline.weight(.semibold))
                Spacer()
                if case .recording(let since) = session.phase {
                    Text(since, style: .timer).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if session.microphoneSilent {
                Label("No sound is reaching the microphone.", systemImage: "mic.slash.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
            }
            Group {
                if session.liveSettled.isEmpty && session.liveVolatile.isEmpty {
                    Text("Listening…").foregroundStyle(.secondary)
                } else {
                    Text(session.liveSettled) + Text(session.liveVolatile).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .lineLimit(4)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: .leading)
            LevelBars(levels: session.levels, height: 22, barWidth: 3)
            // Add to it while talking: a picture and a line of your own (the owner: "allow me to paste an
            // image, add some text, and have a Send button").
            if let notice = session.notice {
                Text(notice).font(.caption).foregroundStyle(.orange)
            }
            if let picture = session.attachment.picture {
                HStack {
                    Image(uiImage: picture).resizable().scaledToFill()
                        .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("Goes with the note").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove", role: .destructive) { session.attach(picture: nil) }.font(.caption)
                }
            }
            TextField("Add a line (optional)", text: Binding(get: { session.attachment.line }, set: { session.attach(line: $0) }), axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                Button {
                    if let image = UIPasteboard.general.image { session.attach(picture: image) } else { nothingToPaste = true }
                } label: { Label("Paste picture", systemImage: "doc.on.clipboard") }
                    .buttonStyle(.bordered)
                PhotoChooser { [id = session.recordingNote] in session.attach(picked: $0, to: id) }.buttonStyle(.bordered)
                Spacer()
                Button { Task { await tap() } } label: { Label("Send", systemImage: "paperplane.fill") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
            .font(.footnote)
            Text("Or say \"send this now\".").font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(radius: 6, y: 2)
        .padding(.leading, 16)
    }

    private func tap() async {
        guard let claude = RecipientStore.shared.builtIn else { return }
        if recordingHere {
            confirming.wrappedValue = true
            talking = false
            UsageLog.shared.action("talk.send")
            // The session sends it to Claude, with any picture and line, however the recording ends (audit M3).
            if let id = await session.stopRecording() {
                // The button cannot be held while it is disabled, so the messages are not offered then.
                let held = session.isHeld(id)
                show(held ? "Not sent: \(session.notice ?? "the picture or line could not be saved.") Open the note to send it."
                     : features.shows(.claude) ? "Sent to Claude when it is written up. Hold the button to see your messages."
                     : "Sent to Claude when it is written up.") { confirming.wrappedValue = false }
            } else {
                confirming.wrappedValue = false
            }
        } else {
            talking = true
            UsageLog.shared.action("talk.start")
            await session.startRecording(localeId: localeId, for: claude)
            guard session.recordingNote != nil else {
                // Refused: never "Listening", or a person would speak into nothing.
                talking = false
                show(session.startFailure ?? "Not recording.")
                return
            }
            show("Listening. Tap again, or say \"send this now\".")
        }
    }

    private func show(_ text: String, then done: (@MainActor () -> Void)? = nil) {
        withAnimation { said = text }
        Task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation { if said == text { said = nil } }
            done?()
        }
    }
}

/// Every note sent to Claude, newest first, with where it stands. Replies arrive here once the app has
/// an inbox of its own (the people session's work); until then Claude answers in the developer's chat.
struct MessagesToClaudeView: View {
    let session: DebriefSession
    var book: VaultBook? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.features) private var features
    private var desk: AgentsDesk { AgentsDesk.shared }

    private var notes: [Note] {
        session.store.notes.filter { note in
            (note.sends ?? []).contains { $0.to == RecipientStore.builtInName } || note.pendingSend?.name == RecipientStore.builtInName
        }
    }

    /// Claude's answers, written into the vault you gave it on the Agents screen: those that answer a note
    /// (by its id), and those that answer nothing in particular.
    private var replies: [AgentsReport.Message] { (desk.report?.messages ?? []).filter { $0.from != "you" } }
    private func replies(to note: Note) -> [AgentsReport.Message] {
        replies.filter { $0.replyTo == note.id }.sorted { $0.at < $1.at }
    }
    private var general: [AgentsReport.Message] {
        let noteIds = Set(notes.map(\.id))
        return replies.filter { $0.replyTo == nil || !noteIds.contains($0.replyTo!) }.sorted { $0.at > $1.at }
    }

    var body: some View {
        List {
            // Your memos and the answers to them first (the actions), then Claude's other messages (the chat),
            // in two sections (the owner, 16 November 2026: "break it into two").
            Section("Your messages and the answers") {
                if notes.isEmpty {
                    Text(features.shows(.claude) ? "Nothing sent to Claude yet. Tap the button and speak." : "Nothing sent to Claude yet.").foregroundStyle(.secondary)
                }
                ForEach(notes) { note in
                    VStack(spacing: DS.Space.xs) {
                        ChatBubble(mine: true, caption: state(note)) {
                            Text(note.title).lineLimit(3)
                        }
                        ForEach(replies(to: note)) { reply($0) }
                    }
                    .padding(.vertical, DS.Space.xxs)
                    .listRowSeparator(.hidden)
                }
            }
            if !general.isEmpty {
                Section("Other messages from Claude") {
                    ForEach(general.prefix(30)) { reply($0) }
                }
            }
            Section {
            } footer: {
                Text(desk.vaultId.isEmpty
                     ? "To see Claude's replies here, give it a vault on the Agents screen: it writes its answers into that vault, encrypted, and only your devices can read them."
                     : "Replies come from your agents vault, refreshed when you open this or pull down.")
            }
        }
        .navigationTitle("Messages to Claude")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .refreshable { if let book { await desk.refresh(book: book) } }
        .task { if let book { await desk.refresh(book: book) } }
    }

    private func reply(_ message: AgentsReport.Message) -> some View {
        ChatBubble(mine: false, from: AvatarSubject.recipient(named: RecipientStore.builtInName),
                   caption: "Claude, " + message.at.formatted(date: .abbreviated, time: .shortened)) {
            Text(message.text)
            if let path = message.image, let data = desk.images[path], let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .listRowSeparator(.hidden)
    }

    private func state(_ note: Note) -> String {
        if note.sendProblem != nil { return "Not sent: open the note to try again" }
        if note.pendingSend != nil { return "Waiting to send" }
        if let sent = note.sends?.last(where: { $0.to == RecipientStore.builtInName }) {
            return "Sent " + sent.at.formatted(date: .abbreviated, time: .shortened)
        }
        return ""
    }
}
