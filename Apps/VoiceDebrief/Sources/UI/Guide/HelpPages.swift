import SwiftUI

/// What reads an answer aloud on one page of Help, with the system voice. It stops when the page goes.
@MainActor
@Observable
final class HelpReader {
    private let speaker = LabSpeaker()
    private(set) var speakingId: String?
    private(set) var problem: String?

    func toggle(_ id: String, text: String, localeId: String) {
        let wasThis = speakingId == id
        stop()
        guard !wasThis else { return }
        problem = nil
        speakingId = id
        Task { @MainActor in
            _ = await speaker.speak(text, localeId: localeId)
            if let why = speaker.problem { problem = why }
            if speakingId == id { speakingId = nil }
        }
    }

    func stop() {
        speaker.stop()
        speakingId = nil
    }
}

/// The frame every page of Help shares: one readable column, the language choice, and the voice.
struct HelpPage<Content: View>: View {
    @ViewBuilder let content: (HelpReader) -> Content
    @State private var reader = HelpReader()
    @AppStorage(HelpLanguage.key) private var choice = ""
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                if let problem = reader.problem {
                    // The speaker's reasons are in English; in another language the page says its own.
                    Text(HelpLanguage.resolve(choice: choice) == .pt
                         ? "Não foi lido em voz alta: a app está a gravar, a ouvir ou a falar." : problem).font(.footnote).foregroundStyle(DS.Palette.amber)
                }
                content(reader)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Palette.ground)
        .helpLanguageChoice()
        .onDisappear { reader.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { reader.stop() }
        }
    }
}

/// One tap between Help's languages: the button says the one it goes to.
private struct HelpLanguageChoice: ViewModifier {
    @AppStorage(HelpLanguage.key) private var choice = ""

    func body(content: Content) -> some View {
        let shown = HelpLanguage.resolve(choice: choice)
        let others = HelpLanguage.allCases.filter { $0 != shown }
        return content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if others.count == 1, let other = others.first {
                    Button(other.name) { choice = other.rawValue }
                } else {
                    Menu(shown.name) {
                        ForEach(others, id: \.self) { other in
                            Button(other.name) { choice = other.rawValue }
                        }
                    }
                }
            }
        }
    }
}

extension View {
    func helpLanguageChoice() -> some View { modifier(HelpLanguageChoice()) }
}

/// A row that opens a page of Help.
struct HelpRow: View {
    let route: HelpRoute
    let symbol: String
    let title: String
    var line: String? = nil

    var body: some View {
        NavigationLink(value: route) {
            HelpRowLabel(symbol: symbol, title: title, line: line)
        }
        .buttonStyle(.plain)
    }
}

struct HelpRowLabel: View {
    let symbol: String
    let title: String
    var line: String? = nil

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.accentColor).frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.TypeScale.heading).multilineTextAlignment(.leading)
                if let line {
                    Text(line).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .dsSurface()
    }
}

/// One question; opened, its answer, what this device says about it, Read aloud and the Open button.
struct HelpAnswerCard: View {
    let item: HelpAnswer
    let reader: HelpReader
    let go: (RootTab) -> Void
    var startsOpen = false

    @State private var toggled = false
    @AppStorage(HelpLanguage.key) private var choice = ""
    @Environment(\.features) private var features

    private var language: HelpLanguage { HelpLanguage.resolve(choice: choice) }
    private var chrome: HelpChrome { HelpChrome.of(language) }
    private var expanded: Bool { startsOpen != toggled }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            question
            if expanded {
                Text(item.text(features)).font(.body)
                deviceLine
                buttons
                hidden
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface()
        .accessibilityElement(children: .contain)
    }

    private var question: some View {
        Button {
            toggled.toggle()
        } label: {
            HStack {
                Text(item.question).font(DS.TypeScale.heading).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var deviceLine: some View {
        if let fact = HelpFact.of(item.id), let line = HelpDevice.now(word: Self.deviceWord).line(fact, language) {
            Label("\(chrome.onThisDevice): \(line)", systemImage: "iphone")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        HStack(spacing: DS.Space.s) {
            Button {
                reader.toggle(item.id, text: "\(item.question) \(item.text(features))", localeId: language.voice)
            } label: {
                Label(reader.speakingId == item.id ? chrome.stopReading : chrome.readAloud,
                      systemImage: reader.speakingId == item.id ? "stop.fill" : "speaker.wave.2.fill")
            }
            .buttonStyle(.borderedProminent)
            if let tab = item.opens, let label = item.opensLabel, features.showsTab(tab) {
                Button(label) {
                    reader.stop()
                    go(tab)
                }
                .buttonStyle(.bordered)
            }
        }
        .controlSize(.regular)
    }

    @ViewBuilder private var hidden: some View {
        if let tab = item.opens, !features.showsTab(tab) {
            Text(language == .pt ? "Ative Show advanced features em Settings para abrir \(tab.title)." : Features.turnOn(to: "open \(tab.title)")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    static var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }
}

/// One subject and its answers.
struct HelpSubjectView: View {
    let subject: HelpSubject
    let go: (RootTab) -> Void
    @AppStorage(HelpLanguage.key) private var choice = ""

    private var language: HelpLanguage { HelpLanguage.resolve(choice: choice) }

    var body: some View {
        HelpPage { reader in
            let book = HelpBook.answers(language)
            ForEach(subject.answerIds.compactMap { id in book.first { $0.id == id } }) {
                HelpAnswerCard(item: $0, reader: reader, go: go)
            }
        }
        .navigationTitle(subject.title(language))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One how-to: numbered steps, each with a symbol.
struct HelpHowToView: View {
    let id: String
    let go: (RootTab) -> Void
    @AppStorage(HelpLanguage.key) private var choice = ""

    private var language: HelpLanguage { HelpLanguage.resolve(choice: choice) }

    var body: some View {
        HelpPage { _ in
            if let howTo = HelpHowTo.all.first(where: { $0.id == id }) {
                page(howTo)
            }
        }
        .navigationTitle(HelpChrome.of(language).howTo)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func page(_ howTo: HelpHowTo) -> some View {
        Text(howTo.title(language))
            .font(DS.TypeScale.title)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: DS.Space.m) {
            ForEach(Array(howTo.steps.enumerated()), id: \.offset) { index, step in
                row(index + 1, step)
            }
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface()
        if let note = howTo.note(language) {
            Text(note).font(.footnote).foregroundStyle(.secondary)
        }
        if let tab = howTo.opens {
            Button {
                go(tab)
            } label: {
                Label(tab.shownTitle, systemImage: tab.symbol)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func row(_ number: Int, _ step: HelpHowTo.Step) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.accentColor, in: Circle())
            Image(systemName: step.symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30)
                .accessibilityHidden(true)
            Text(step.text(language)).font(.callout)
        }
        .accessibilityElement(children: .combine)
    }
}
