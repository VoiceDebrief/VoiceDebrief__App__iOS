import SwiftUI

/// On the page of a voice note from another app: whose voice it is, who it is from, the date its file name carries, and "wrong
/// language, run again in ...".
struct ReceivedSection: View {
    let noteId: String
    let session: DebriefSession
    @State private var typing = false
    @State private var typed = ""
    @State private var names: [String] = []
    @State private var recent: [String] = []
    @State private var languages: [String] = []
    /// The language chosen, waiting for the answer.
    @State private var rerunIn: String?
    @AppStorage(ReadyNotice.answeredKey) private var noticeAnswered = false
    @State private var notAllowed = false

    var body: some View {
        if let note = session.store.note(noteId) {
            Section {
                Picker("Whose voice is it?", selection: Binding(
                    get: { !note.isReceived },
                    set: { session.store.setMine(noteId, $0) })) {
                    Text("Someone else").tag(false)
                    Text("Mine").tag(true)
                }
                .disabled(note.processing || session.workingText(for: noteId) != nil)
                if let other = note.debriefMadeTheOtherWay { writtenTheOtherWay(note, other) }
                if note.isReceived { fromMenu(note) }
                if let day = Received.dateInFileName(of: note.run.source) {
                    Label("Its file name is dated \(Received.dayText(day))", systemImage: "calendar")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                languageMenu(note)
                if note.isReceived, !noticeAnswered { noticeOffer }
                if notAllowed {
                    Text("Notifications are off for VoiceDebrief in the Settings app, so it cannot tell you.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .alert("Who is it from?", isPresented: $typing) {
                TextField("Name", text: $typed)
                Button("Save") { set(typed) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Run again in \(rerunIn.map(LocaleNames.name) ?? "")?", isPresented: Binding(
                get: { rerunIn != nil }, set: { if !$0 { rerunIn = nil } }
            ), titleVisibility: .visible) {
                Button("Run again") { rerun() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(rerunMessage(note))
            }
            .task { await load() }
        }
    }

    /// Said after "Whose voice is it?" is changed, with the way to write it again. Nothing runs by itself.
    @ViewBuilder private func writtenTheOtherWay(_ note: Note, _ words: String) -> some View {
        let reach = DebriefReach.current
        VStack(alignment: .leading, spacing: 8) {
            Label(words, systemImage: Icon.warning)
                .font(.footnote)
                .foregroundStyle(DS.Palette.amber)
            if reach.canDebrief, note.hasEnoughWordsForDebrief, !(reach == .online && note.isForAPerson) {
                if reach == .online {
                    Text(note.isReceived
                         ? "Writing it again sends the transcript text, which is somebody else's words, online."
                         : "Writing it again sends the transcript text online.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button(reach == .online ? "Write the debrief again online" : "Write the debrief again") {
                    session.writeDebrief(noteId)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(note.processing || session.workingText(for: noteId) != nil)
            }
        }
    }

    /// Offered until it is answered once; after that it is a switch in Settings.
    private var noticeOffer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A notification can say when the debrief of a voice note like this is ready.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Tell me when it is ready") { Task { notAllowed = await !ReadyNotice.shared.switchOn() } }
                    .buttonStyle(.bordered)
                Button("Not now") { ReadyNotice.shared.switchOff() }
                    .buttonStyle(.borderless)
            }
            .controlSize(.small)
        }
    }

    private func fromMenu(_ note: Note) -> some View {
        Menu {
            ForEach(names.filter { $0 != note.fromName }, id: \.self) { name in
                Button(name) { set(name) }
            }
            Button("Type a name") {
                typed = note.fromName ?? ""
                typing = true
            }
            if note.fromName != nil {
                Button("Take the name off", role: .destructive) { set(nil) }
            }
        } label: {
            Label(note.fromName.map { "From \($0)" } ?? "Say who it is from", systemImage: "person")
        }
    }

    private func languageMenu(_ note: Note) -> some View {
        Menu {
            ForEach(recent.filter { $0 != note.run.localeId }, id: \.self) { id in
                Button(LocaleNames.name(id)) { rerunIn = id }
            }
            Menu("Every language") {
                ForEach(languages.filter { $0 != note.run.localeId }, id: \.self) { id in
                    Button(LocaleNames.name(id)) { rerunIn = id }
                }
            }
        } label: {
            Label("Heard as \(LocaleNames.name(note.run.localeId)). Wrong language?", systemImage: "globe")
                .multilineTextAlignment(.leading)
        }
        .disabled(note.processing || session.workingText(for: noteId) != nil || session.isRecordingNote(noteId)
                  || session.store.audioURL(for: noteId) == nil)
    }

    private func load() async {
        let record = ShareRecordKeeper.shelf?.read()
        names = record?.senders.map(\.name) ?? []
        recent = record?.recentLanguages ?? []
        languages = await SpeechFileTranscriber.supportedLocaleIds()
    }

    private func set(_ name: String?) {
        session.store.setSender(noteId, name)
        ShareRecordKeeper.shelf?.change {
            $0.remember(sender: name, localeId: session.store.note(noteId)?.run.localeId)
        }
        names = ShareRecordKeeper.shelf?.read()?.senders.map(\.name) ?? []
    }

    private func rerun() {
        guard let id = rerunIn else { return }
        rerunIn = nil
        ShareRecordKeeper.shelf?.change {
            $0.remember(language: id)
            $0.remember(sender: session.store.note(noteId)?.fromName, localeId: id)
        }
        session.reprocess(noteId, localeId: id)
    }

    private func rerunMessage(_ note: Note) -> String {
        var text = "The voice note is transcribed again, and the transcript is replaced if words are found."
        // Said before it happens, whenever the online debrief is what would write it.
        if DebriefReach.current == .online, !note.isForAPerson, note.transcriptOnly != true {
            text += note.isReceived
                ? " The transcript text, which is somebody else's words, is sent online to write the debrief."
                : " The transcript text is sent online to write the debrief."
        }
        return text
    }
}
