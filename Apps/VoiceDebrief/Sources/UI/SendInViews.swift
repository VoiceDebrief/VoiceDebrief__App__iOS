import SwiftUI
import Translation

/// The names the app knows, which a translation must not change.
@MainActor
enum KnownNames {
    static func of(_ note: Note) -> [String] {
        var out = GlossaryStore.shared.terms.map(\.word)
        out += RecipientStore.shared.added.map(\.name)
        if let from = note.fromName { out.append(from) }
        if let info = note.infographic {
            out += (info.steps.map(\.who) + info.tasks.map(\.who)).filter { !["me", "i", "eu", "yo"].contains($0.lowercased()) }
        }
        return out
    }
}

/// Where a translation is, when it is not there yet.
struct TranslationStatusRows: View {
    let translator: Translator

    var body: some View {
        switch translator.phase {
        case .idle, .done:
            EmptyView()
        case .needsPack:
            Label("A language pack is needed. Your device will ask before it downloads.", systemImage: "arrow.down.circle")
                .font(.callout)
            Button("Download the language") { Task { await translator.retry() } }
        case .working:
            HStack(spacing: 10) {
                ProgressView()
                Text("Translating…").font(.callout).foregroundStyle(.secondary)
            }
        case .failed(let why):
            Label(why, systemImage: Icon.warning).font(.callout).foregroundStyle(DS.Palette.amber)
            Button("Try again") { Task { await translator.retry() } }
        }
    }
}

/// A translated line as it is read before it goes: a doubtful one says so, with the original under it.
struct TranslatedLineRow: View {
    let line: TranslatedLine

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch line.kind {
            case .heading: Text(line.text).font(DS.TypeScale.eyebrow).foregroundStyle(.secondary)
            case .bullet: Text("• " + line.text)
            case .paragraph: Text(line.text)
            }
            if line.check {
                Label("Check this line against the original", systemImage: Icon.warning)
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.amber)
                Text(line.original).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }
}

/// What the check looks at, said wherever a translation is read.
enum TranslationNote {
    static func checked(from source: String, to target: String) -> String {
        var text = "Numbers, dates, money and the names the app knows are compared with the original. The meaning is not checked: a model can turn a sentence round."
        if !TranslationCheck.readsNumberWords(source, target) {
            text += " Numbers written as words cannot be compared in this language."
        }
        if target == "pt" {
            text += " The app cannot tell whether the Portuguese is that of Portugal or of Brazil."
        }
        return text
    }
}

/// "Send in" on the email sheet: the language, and the translation to read before it goes.
struct SendInSection: View {
    @Binding var languageId: String
    @Binding var both: Bool
    let sourceLocale: String
    let translator: Translator
    /// Nil when what is chosen goes as written.
    let made: Outgoing?
    let layout: InfoKind?
    let seconds: Double?
    /// The recording is switched on.
    let recording: Bool

    private var source: String { TranslationTarget.id(ofLocale: sourceLocale) }

    var body: some View {
        Section {
            Picker("Send in", selection: $languageId) {
                Text("As written (\(LocaleNames.language(sourceLocale)))").tag("")
                ForEach(LanguageList.shared.targets.filter { $0.id != source }) { target in
                    Text(target.menuName).tag(target.id)
                }
                // A remembered language stays shown, even when it is the note's own or not listed here.
                if !languageId.isEmpty, languageId == source || !LanguageList.shared.targets.contains(where: { $0.id == languageId }) {
                    Text(LanguageList.shared.target(languageId).menuName).tag(languageId)
                }
            }
            if !languageId.isEmpty, languageId != source {
                Toggle("Original and translation", isOn: $both)
                TranslationStatusRows(translator: translator)
            }
        } footer: {
            Text("Translated on this device. The note is not changed, and the translation is not saved.")
        }
        if let made {
            Section {
                if let subject = made.subject {
                    LabeledContent("Subject", value: subject)
                    if made.subjectCheck {
                        Label("Check the subject against the original", systemImage: Icon.warning)
                            .font(.footnote)
                            .foregroundStyle(DS.Palette.amber)
                    }
                }
                ForEach(Array(made.lines.enumerated()), id: \.offset) { _, line in TranslatedLineRow(line: line) }
                ForEach(Array(made.transcriptLines.enumerated()), id: \.offset) { _, line in TranslatedLineRow(line: line) }
                if let info = made.infographic, let layout {
                    InfographicView(info: info, layout: layout, seconds: seconds, labels: made.labels)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.hero))
                }
                OriginalPartsRows(made: made, source: source, layout: layout, seconds: seconds)
                if recording {
                    Label("The recording goes too, as it was spoken.", systemImage: "waveform").font(.footnote)
                }
            } header: {
                Text("Read it before it goes")
            } footer: {
                Text(TranslationWords.attribution(from: source, to: "en") + ". " + TranslationNote.checked(from: source, to: languageId))
            }
        }
    }
}

/// What goes as written beside the translation.
struct OriginalPartsRows: View {
    let made: Outgoing
    let source: String
    let layout: InfoKind?
    let seconds: Double?

    var body: some View {
        if !made.originalLines.isEmpty || made.originalInfographic != nil {
            Text("Also goes, as written (\(TranslationWords.name(of: source, in: "en")))")
                .font(.headline)
            ForEach(Array(made.originalLines.enumerated()), id: \.offset) { _, line in TranslatedLineRow(line: line) }
            if let info = made.originalInfographic, let layout {
                InfographicView(info: info, layout: layout, seconds: seconds, labels: .english)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.hero))
            }
        }
    }
}

/// On a note's page: the debrief in the language the person reads in, one tap from the original. The
/// suggested reply stays in the sender's language, which is what would be sent, with its meaning beside it.
struct TranslatedDebriefSection: View {
    let debrief: String
    let localeId: String
    let target: String
    let answers: [String: String]
    let names: [String]
    let checklistKey: String
    /// Who wrote the debrief, as the original card says it.
    let author: String?
    let showOriginal: () -> Void
    @State private var ticked: Set<String> = []

    private var tickKey: String { "vd.tasksDone.\(checklistKey)" }
    private var source: String { TranslationTarget.id(ofLocale: localeId) }

    private var lines: [TranslatedLine] {
        DebriefTranslation.lines(DebriefTranslation.parts(DebriefPrompt.withoutSuggestedReply(debrief), to: target),
                                 answers: answers, from: source, to: target, names: names)
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                if let reply = DebriefPrompt.suggestedReply(in: debrief) { suggestion(reply) }
                Text(TranslationWords.attribution(from: source, to: "en") + ". " + TranslationNote.checked(from: source, to: target))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                if let author { Text(author).font(.caption).foregroundStyle(.secondary) }
                Text(DebriefAuthor.warning).font(.caption).foregroundStyle(.secondary)
                Button("Show the original", action: showOriginal)
                    .buttonStyle(.bordered)
            }
            .padding(.vertical, 6)
            .onAppear { ticked = Set(UserDefaults.standard.stringArray(forKey: tickKey) ?? []) }
        }
    }

    /// Ticked under the original's words, so a task ticked in one language is ticked in the other.
    @ViewBuilder private func row(_ line: TranslatedLine) -> some View {
        let isTask = line.kind == .bullet && DebriefMarkdown.isActionsHeading(line.section) && !DebriefMarkdown.isNoActions(line.original)
        if isTask {
            let done = ticked.contains(line.original)
            Button {
                if done { ticked.remove(line.original) } else { ticked.insert(line.original) }
                UserDefaults.standard.set(Array(ticked), forKey: tickKey)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(done ? DS.Palette.green : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        TaskLineText(task: TaskWords.shown(line.text, language: target), done: done)
                        if line.check {
                            Text("Check this line against the original: \(TaskWords.oneLine(line.original))")
                                .font(.footnote)
                                .foregroundStyle(DS.Palette.amber)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(done ? [.isButton, .isSelected] : .isButton)
        } else {
            TranslatedLineRow(line: line)
        }
    }

    private func suggestion(_ reply: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Suggested reply, in \(LocaleNames.language(localeId))").font(DS.TypeScale.eyebrow).foregroundStyle(.secondary)
            Text(reply)
            if let meaning = answers[reply] {
                Text("What it means").font(DS.TypeScale.eyebrow).foregroundStyle(.secondary)
                Text(meaning).foregroundStyle(.secondary)
                if !TranslationCheck.isSure(reply, meaning, from: source, to: target, names: names) {
                    Label("Check this line against the original", systemImage: Icon.warning)
                        .font(.footnote)
                        .foregroundStyle(DS.Palette.amber)
                }
            }
            Text("A suggestion from a model. Copy and Share take the reply, not its meaning. Nothing is sent by itself.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { UIPasteboard.general.string = reply } label: { Label("Copy", systemImage: "doc.on.doc") }
                ShareLink(item: reply) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 6)
    }
}

/// What a note's page asks the translator when the debrief is read in another language.
enum DebriefReading {
    static func job(debrief: String, localeId: String, target: String) -> TranslationJob {
        var texts = DebriefTranslation.parts(DebriefPrompt.withoutSuggestedReply(debrief), to: target).compactMap(\.ask)
        if let reply = DebriefPrompt.suggestedReply(in: debrief) { texts.append(reply) }
        return TranslationJob(source: localeId, target: target, texts: TranslationJob.unique(texts))
    }
}

/// On a contact's page: the language they are written to in.
struct ContactLanguageSection: View {
    let recipient: Recipient
    private let book = LanguageBook.shared

    var body: some View {
        Section {
            Picker("Language", selection: Binding(get: { book.language(for: recipient.link) ?? "" },
                                                  set: { book.set($0, for: recipient.link) })) {
                Text("Not set").tag("")
                ForEach(LanguageList.shared.targets) { Text($0.menuName).tag($0.id) }
            }
        } footer: {
            Text("Offered when you email or share a note for them in a language. Kept in this app: it is not in their link or QR code. A note sent in the app goes as written.")
        }
        .task { await LanguageList.shared.load() }
    }
}
