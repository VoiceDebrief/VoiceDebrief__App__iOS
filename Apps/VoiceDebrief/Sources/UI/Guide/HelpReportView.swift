import SwiftUI
import UIKit

/// The words of "Tell us what went wrong", in Help's languages. The text that goes is in the person's own
/// words; the facts under it are written in English for whoever reads it.
private struct ReportWords {
    let placeholder, kept, clear, facts, factsNote, exact, share, copy, copied, maySee, send, sending, sent, how: String

    static func of(_ language: HelpLanguage) -> ReportWords {
        switch language {
        case .en: english
        case .pt: portuguese
        }
    }

    static let english = ReportWords(
        placeholder: "What happened? Write it, or press the microphone and say it.",
        kept: "What you write is kept in this app's settings on this device until you send it to the developer or press Clear. The device's own backup, if on, includes it.",
        clear: "Clear",
        facts: "Add facts about the app",
        factsNote: "The version, the device model, the system version, how debriefs are written here and counts of failures on the notes kept here. Never a note, a recording, a transcript, a name or a key.",
        exact: "This is exactly what goes",
        share: "Share this text",
        copy: "Copy",
        copied: "Copied.",
        maySee: "The developer may not see what you send this way. Sharing the text yourself is the surer way.",
        send: "Send to the developer",
        sending: "Sending",
        sent: "Sent. No answer comes back in the app.",
        how: "Send to the developer seals this text on this device to the developer's key and puts it in an inbox on a server, with the time. The link to that inbox is public, so anyone can add to it, but only the developer's private key opens what is there. No answer comes back in the app.")

    static let portuguese = ReportWords(
        placeholder: "O que aconteceu? Escreva, ou toque no microfone e diga.",
        kept: "O que escreve fica nas definições desta app, neste aparelho, até o enviar a quem desenvolve a app ou tocar em Apagar. A cópia de segurança do aparelho, se ligada, inclui-o.",
        clear: "Apagar",
        facts: "Juntar factos sobre a app",
        factsNote: "A versão, o modelo do aparelho, a versão do sistema, como os debriefs são escritos aqui e quantas falhas houve nas notas guardadas aqui. Nunca uma nota, uma gravação, uma transcrição, um nome ou uma chave.",
        exact: "É exatamente isto que vai",
        share: "Partilhar este texto",
        copy: "Copiar",
        copied: "Copiado.",
        maySee: "Quem desenvolve a app pode não ver o que envia assim. Partilhar o texto é o caminho mais seguro.",
        send: "Enviar a quem desenvolve a app",
        sending: "A enviar",
        sent: "Enviado. Não chega resposta na app.",
        how: "Enviar a quem desenvolve a app sela este texto neste aparelho com a chave dessa pessoa e coloca-o numa caixa de entrada num servidor, com a hora. A ligação para essa caixa é pública, por isso qualquer pessoa pode lá juntar mensagens, mas só a chave privada de quem desenvolve a abre. Não chega resposta na app.")
}

/// The person writes or says what happened, reads the exact text, and chooses how it goes. Nothing goes
/// until a button is pressed.
struct HelpReportView: View {
    /// Kept when the page or its sheet closes, until sent or cleared.
    @AppStorage private var words: String
    @State private var addFacts: Bool
    @State private var sending = false
    @State private var said: Said?
    @AppStorage(HelpLanguage.key) private var choice = ""
    @Environment(\.helpStore) private var store

    /// "Sent." or "Copied.", and what it was said about: it goes when that changes.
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
        let own = ReportWords.of(language)
        let text = HelpReport.text(words: words, facts: facts)
        return HelpPage { _ in
            writing(own)
            preview(own, text)
            ways(own, text)
        }
        .navigationTitle(HelpChrome.of(language).report)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func writing(_ own: ReportWords) -> some View {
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

    @ViewBuilder private func preview(_ own: ReportWords, _ text: String) -> some View {
        DSSectionHeader(title: own.exact, symbol: "doc.text")
        Text(text)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
            .padding(DS.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurface()
    }

    @ViewBuilder private func ways(_ own: ReportWords, _ text: String) -> some View {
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
        if DeveloperLane.builtIn != nil {
            Text(own.maySee).font(.callout)
            Text(own.how).font(.footnote).foregroundStyle(.secondary)
            Button {
                Task { await send(text, own) }
            } label: {
                Label(sending ? own.sending : own.send, systemImage: "paperplane")
            }
            .buttonStyle(.borderless)
            .disabled(empty || sending)
        }
        if let said, said.words == words, said.addFacts == addFacts {
            Text(said.line).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func say(_ line: String) {
        said = Said(line: line, words: words, addFacts: addFacts)
    }

    /// The developer's lane, as Your activity uses it. With the facts off, the message's header leaves the
    /// version out too.
    private func send(_ text: String, _ own: ReportWords) async {
        guard let lane = DeveloperLane.builtIn, !sending else { return }
        sending = true
        defer { sending = false }
        let written = words
        let body = Data(text.utf8)
        let app = addFacts ? AppInfo.versionLine() : ""
        let now = Date()
        let header = DeveloperLane.Header(kind: "voicedebrief/feedback/v1", note: "feedback-\(Int(now.timeIntervalSince1970))",
                                          part: 1, of: 1, name: "feedback.txt", size: body.count,
                                          sha256: DeveloperLane.sha256Hex(body), app: app,
                                          sentAt: ISO8601DateFormatter().string(from: now))
        do {
            try await lane.send([try DeveloperLane.message(header: header, body: body)]) { _, _ in }
            // Sent, so no longer kept; anything typed while it was going stays.
            if words == written { words = "" }
            say(own.sent)
            UsageLog.shared.action("help.report.sent")
        } catch {
            say(HelpReport.notSent(error, language: language))
        }
    }
}
