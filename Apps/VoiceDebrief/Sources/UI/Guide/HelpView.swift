import SwiftUI

/// The pages under Help, on whichever stack Help is in.
enum HelpRoute: Hashable {
    case subject(HelpSubject)
    case howTo(String)
    case report
}

/// Help: a search field, the how-tos, the subjects with their answers, and a way to say what went wrong.
/// The answers are written by hand. It is not a chatbot: no model, no network, nothing stored. Only "Tell us
/// what went wrong" can send anything, and only when a button there is pressed.
struct HelpView: View {
    /// The place Help was opened from: its few likely answers are shown first.
    var context: HelpContext? = nil
    var go: (RootTab) -> Void = { _ in }

    @State private var question = ""
    @AppStorage(HelpLanguage.key) private var choice = ""

    private var language: HelpLanguage { HelpLanguage.resolve(choice: choice) }
    private var chrome: HelpChrome { HelpChrome.of(language) }
    private var asking: Bool { !question.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HelpPage { reader in
            searchField
            if asking {
                results(reader)
            } else {
                likely(reader)
                howTos
            }
            subjects
            links
        }
        .navigationTitle(chrome.title)
        .navigationDestination(for: HelpRoute.self) { destination($0) }
    }

    @ViewBuilder private func destination(_ route: HelpRoute) -> some View {
        switch route {
        case .subject(let subject): HelpSubjectView(subject: subject, go: go)
        case .howTo(let id): HelpHowToView(id: id, go: go)
        case .report: HelpReportView()
        }
    }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            TextField(chrome.placeholder, text: $question, axis: .vertical)
                .lineLimit(1...3)
                .voiceInput($question)
                .submitLabel(.search)
                .padding(DS.Space.s)
                .dsSurface()
            Text(chrome.intro).font(.footnote).foregroundStyle(.secondary)
            if language != .en {
                Text(chrome.dictation).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func results(_ reader: HelpReader) -> some View {
        let found = HelpBook.find(question, language: language)
        if found.isEmpty {
            Text(chrome.nothing).font(.callout)
        } else {
            DSSectionHeader(title: found.count == 1 ? chrome.bestOne : chrome.bestMany, symbol: "text.bubble")
            ForEach(found) { HelpAnswerCard(item: $0, reader: reader, go: go, startsOpen: true) }
        }
    }

    @ViewBuilder private func likely(_ reader: HelpReader) -> some View {
        if let context {
            let book = HelpBook.answers(language)
            DSSectionHeader(title: chrome.here, symbol: "mappin")
            ForEach(context.likely.compactMap { id in book.first { $0.id == id } }) {
                HelpAnswerCard(item: $0, reader: reader, go: go)
            }
        }
    }

    @ViewBuilder private var howTos: some View {
        DSSectionHeader(title: chrome.howTo, symbol: "list.number")
        ForEach(HelpHowTo.all) { item in
            HelpRow(route: .howTo(item.id), symbol: item.symbol, title: item.title(language))
        }
    }

    @ViewBuilder private var subjects: some View {
        DSSectionHeader(title: chrome.subjects, symbol: "questionmark.circle")
        ForEach(HelpSubject.allCases, id: \.self) { subject in
            HelpRow(route: .subject(subject), symbol: subject.symbol, title: subject.title(language))
        }
    }

    @ViewBuilder private var links: some View {
        HelpRow(route: .report, symbol: "exclamationmark.bubble", title: chrome.report, line: chrome.reportLine)
        Button {
            go(.guide)
        } label: {
            HelpRowLabel(symbol: "book", title: chrome.guide, line: chrome.guideLine)
        }
        .buttonStyle(.plain)
    }
}
