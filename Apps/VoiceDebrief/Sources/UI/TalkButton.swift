import SwiftUI
import UIKit

/// Talk, from anywhere in the app: tap, speak, tap, and it goes to whoever the card shows under "To:", a
/// contact or Claude (developer), or is kept for you alone (the owner, 14 November 2026: "click on it, start
/// talking, click on it, it sends"). Saying "send this now", or pressing play/pause on headphones, also
/// finishes it. The session holds who the recording is for, so the card and the send cannot differ.
struct TalkButton: View {
    let session: DebriefSession
    var book: VaultBook? = nil
    /// Notes' list and answer page: no button while nothing is being recorded. The card and the button of a
    /// recording are there as anywhere, raised above the box at the bottom.
    var idleHidden = false
    /// With the keyboard up there is no room to raise the button above the box.
    @State private var keyboardUp = false
    @AppStorage("vd.localeId") private var localeId = ""
    @AppStorage("vd.talking") private var talking = false
    @AppStorage(TalkReceiver.key) private var stored: String?
    @State private var showingMessages = false
    @State private var said: String?
    @State private var nothingToPaste = false
    @Environment(\.features) private var features
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    private var recordingHere: Bool { talking && session.recordingNote != nil }

    private var offered: [Recipient] { RecipientStore.shared.offered(features) }
    /// Who the next tap starts a note for; nil is "Just me".
    private var chosen: Recipient? { TalkReceiver.resolve(stored: stored, offered: offered) }
    /// Who the recording being made is for, else who the next one would be.
    private var receiver: String? { recordingHere ? session.recordingRecipient?.name : chosen?.name }

    private var showsButton: Bool {
        TalkButtonPlace.showsButton(idleHidden: idleHidden, talking: talking, recording: session.recordingNote != nil)
    }

    private var mainButton: some View {
        Button {
            Task { await tap() }
        } label: {
            Image(systemName: recordingHere ? (receiver == nil ? "checkmark" : "paperplane.fill") : "waveform.circle.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(recordingHere ? Color.red : Color.accentColor, in: Circle())
                .shadow(radius: 4, y: 2)
                .symbolEffect(.pulse, isActive: recordingHere)
        }
        .buttonStyle(.plain)
        .disabled(localeId.isEmpty || (session.recordingNote != nil && !talking))
        .accessibilityLabel(recordingHere ? TalkWords.finish(receiver) : TalkWords.start(receiver))
        .contextMenu {
            if features.shows(.agents) {
                Button("Messages to Claude", systemImage: "bubble.left.and.bubble.right") { showingMessages = true }
            }
        }
    }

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
            if showsButton { mainButton }
        }
        .padding(.trailing, 16)
        .padding(.bottom, TalkButtonPlace.bottomPadding(raised: !(widthClass == .regular && heightClass == .regular),
                                                        overBox: TalkButtonPlace.lifts(idleHidden: idleHidden,
                                                                                       keyboardUp: keyboardUp)))
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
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

    /// Who it goes to, changeable until Send, and remembered for next time.
    private var receiverMenu: some View {
        Menu {
            Picker("To", selection: Binding(get: { session.recordingRecipient?.link ?? "" }, set: { link in
                let to = offered.first { $0.link == link }
                session.redirectRecording(to: to)
                stored = to?.link ?? ""
            })) {
                Text(TalkWords.justMeChoice).tag("")
                ForEach(offered) { Text($0.name).tag($0.link) }
            }
        } label: {
            HStack(spacing: 6) {
                Text("To: \(TalkWords.name(receiver))").multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("To: \(TalkWords.name(receiver)). Change who it goes to")
    }

    /// While talking from any screen: what is being heard, how long, the level, and how to send
    /// (the owner, 14 November 2026: "I need a visual clue, show me the text; it is fine to take more room").
    private var liveBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "circle.fill").foregroundStyle(.red).font(.caption)
                Text(TalkWords.title(receiver)).font(.subheadline.weight(.semibold))
                Spacer()
                if case .recording(let since) = session.phase {
                    Text(since, style: .timer).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            receiverMenu
            if receiver == nil {
                Text(OnlineDebriefConsent.sentLine(device: deviceWord, sendsTranscript: DebriefReach.current == .online))
                    .font(.caption).foregroundStyle(.secondary)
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
                    Text(TalkWords.picture(receiver)).font(.caption).foregroundStyle(.secondary)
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
            }
            .font(.footnote)
            Button { Task { await tap() } } label: {
                Label(TalkWords.finishButton(receiver), systemImage: receiver == nil ? "checkmark" : "paperplane.fill")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            Text(TalkWords.spokenHint(receiver)).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(radius: 6, y: 2)
        .padding(.leading, 16)
    }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    private func tap() async {
        if recordingHere {
            talking = false
            UsageLog.shared.action("talk.send")
            // Who it is for as Send is pressed; the session holds it from here. The session sends it, with any
            // picture and line, however the recording ends (audit M3).
            let to = session.recordingRecipient
            if let id = await session.stopRecording() {
                show(afterwards(to, id: id))
            }
        } else {
            talking = true
            UsageLog.shared.action("talk.start")
            await session.startRecording(localeId: localeId, for: chosen)
            guard session.recordingNote != nil else {
                // Refused: never "Listening", or a person would speak into nothing.
                talking = false
                show(session.startFailure ?? "Not recording.")
                return
            }
            // No name here: the card shows it, and it can change while this is still up.
            show("Listening. Tap again to finish.")
        }
    }

    /// What is said once the note is finished.
    private func afterwards(_ to: Recipient?, id: String) -> String {
        guard let to else {
            // Said here: the card that would show the notice has gone.
            if session.isHeld(id) { return session.notice ?? "The picture or line could not be saved." }
            return OnlineDebriefConsent.sentLine(device: deviceWord, sendsTranscript: DebriefReach.current == .online)
        }
        if session.isHeld(id) {
            return "Not sent to \(to.name): \(session.notice ?? "the picture or line could not be saved.") Open the note to send it."
        }
        // The messages are offered only for Claude, and only while the button offers them.
        let messages = RecipientStore.shared.isBuiltIn(to) && features.shows(.agents)
        return "Sent to \(to.name) when it is written up." + (messages ? " Hold the button to see your messages." : "")
    }

    private func show(_ text: String) {
        withAnimation { said = text }
        Task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation { if said == text { said = nil } }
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
                            Text(note.title(using: GlossaryStore.shared.rules)).lineLimit(3)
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
