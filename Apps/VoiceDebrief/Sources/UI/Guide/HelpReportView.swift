import SwiftUI
import UIKit

/// The words of "Tell us what went wrong", in Help's languages. The text that goes is in the person's own
/// words; the facts under it are written in English for whoever reads it.
struct HelpReportWords {
    let placeholder, kept, clear, facts, factsNote, exact, share, copy, copied: String

    static func of(_ language: HelpLanguage) -> HelpReportWords {
        switch language {
        case .en: english
        case .pt: portuguese
        }
    }

    static let english = HelpReportWords(
        placeholder: "What happened? Write it, or press the microphone and say it.",
        kept: "What you write is kept in this app's settings on this device until you press Clear. The device's own backup, if on, includes it.",
        clear: "Clear",
        facts: "Add facts about the app",
        factsNote: "The version, the device model, the system version, how debriefs are written here and counts of failures on the notes kept here. Never a note, a recording, a transcript, a name or a key.",
        exact: "This is exactly what goes",
        share: "Share this text",
        copy: "Copy",
        copied: "Copied.")

    static let portuguese = HelpReportWords(
        placeholder: "O que aconteceu? Escreva, ou toque no microfone e diga.",
        kept: "O que escreve fica nas definições desta app, neste aparelho, até tocar em Apagar. A cópia de segurança do aparelho, se ligada, inclui-o.",
        clear: "Apagar",
        facts: "Juntar factos sobre a app",
        factsNote: "A versão, o modelo do aparelho, a versão do sistema, como os debriefs são escritos aqui e quantas falhas houve nas notas guardadas aqui. Nunca uma nota, uma gravação, uma transcrição, um nome ou uma chave.",
        exact: "É exatamente isto que vai",
        share: "Partilhar este texto",
        copy: "Copiar",
        copied: "Copiado.")
}

/// The person writes or says what happened, reads the exact text, and shares or copies it. The app sends
/// nothing from this page itself.
struct HelpReportView: View {
    /// Kept when the page or its sheet closes, until cleared.
    @AppStorage private var words: String
    @State private var addFacts: Bool
    @State private var said: Said?
    @AppStorage(HelpLanguage.key) private var choice = ""
    @Environment(\.helpStore) private var store

    /// "Copied.", and what it was said about: it goes when that changes.
    private struct Said {
        let line: String
        let words: String
        let addFacts: Bool
    }

    /// `words` and `addFacts` are for the sample launch's picture, which keeps its words apart.
    init(words: String = "", addFacts: Bool = false) {
        _words = AppStorage(wrappedValue: words, words.isEmpty ? "vd.help.report.words" : "vd.help.report.sample")
        _addFacts = State(initialValue: addFacts)
    }

    private var language: HelpLanguage { HelpLanguage.resolve(choice: choice) }

    private var facts: HelpReportFacts? {
        guard addFacts else { return nil }
        return HelpReportFacts(app: AppInfo.versionLine(), device: Diagnostics.machineIdentifier(),
                               system: ProcessInfo.processInfo.operatingSystemVersionString,
                               debriefs: HelpReport.debriefWay(DebriefReach.current),
                               errors: HelpReport.errorKinds(notes: store?.notes ?? [], events: UsageLog.shared.events))
    }

    private var empty: Bool { words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !addFacts }

    var body: some View {
        let own = HelpReportWords.of(language)
        let text = HelpReport.text(words: words, facts: facts)
        return HelpPage { _ in
            writing(own)
            preview(own, text)
            ways(own, text)
        }
        .navigationTitle(HelpChrome.of(language).report)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func writing(_ own: HelpReportWords) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            TextField(own.placeholder, text: $words, axis: .vertical)
                .lineLimit(3...10)
                .voiceInput($words)
                .padding(DS.Space.s)
                .dsSurface()
            Text(own.kept).font(.footnote).foregroundStyle(.secondary)
            if !words.isEmpty {
                Button(own.clear, role: .destructive) { words = "" }.font(.footnote)
            }
            Toggle(own.facts, isOn: $addFacts)
            Text(own.factsNote).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func preview(_ own: HelpReportWords, _ text: String) -> some View {
        DSSectionHeader(title: own.exact, symbol: "doc.text")
        Text(text)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurface()
    }

    @ViewBuilder private func ways(_ own: HelpReportWords, _ text: String) -> some View {
        HStack(spacing: DS.Space.s) {
            ShareLink(item: text) {
                Label(own.share, systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            Button {
                UIPasteboard.general.string = text
                say(own.copied)
            } label: {
                Label(own.copy, systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
        }
        .disabled(empty)
        if let said, said.words == words, said.addFacts == addFacts {
            Text(said.line).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func say(_ line: String) {
        said = Said(line: line, words: words, addFacts: addFacts)
    }
}
