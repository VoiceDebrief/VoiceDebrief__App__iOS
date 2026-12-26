import SwiftUI
import Translation

/// The translation under a note's transcript. It is not stored: the transcript stays as it was.
struct TranslationSection: View {
    let state: TranslationState
    /// The language the note was spoken in.
    let source: String
    let onClear: () -> Void

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .needsPack(let name):
            Section("Translation") {
                Label("The \(name) language pack is needed. Your device will ask before it downloads.", systemImage: "arrow.down.circle")
                    .font(.callout)
                ProgressView()
            }
        case .working(let name):
            Section("Translation") {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Translating to \(name)…").font(.callout).foregroundStyle(.secondary)
                }
            }
        case .done(let name, let text):
            Section {
                Text(text).textSelection(.enabled)
                Button("Clear translation", action: onClear)
            } header: {
                Text("Translation: \(name)")
            } footer: {
                Text("Translated on this device from \(source). The transcript above is unchanged, and the translation is not saved.")
            }
        case .failed(let why):
            Section("Translation") {
                Label(why, systemImage: Icon.warning).font(.callout).foregroundStyle(DS.Palette.amber)
                Button("Close", action: onClear)
            }
        }
    }
}

extension NoteDetailView {
    /// Starts a translation of the transcript as it is shown (fixes applied, hesitations left out).
    @MainActor func startTranslation(_ target: TranslationTarget, note: Note) async {
        let source = Locale(identifier: note.run.localeId).language
        let availability = LanguageAvailability()
        let status = await availability.status(from: source, to: target.language)
        switch status {
        case .unsupported:
            translation = .failed("This device cannot translate from \(LocaleNames.language(note.run.localeId)) to \(target.menuName).")
            return
        case .supported:
            translation = .needsPack(target.menuName)
        default:
            translation = .working(target.menuName)
        }
        translationTarget = target
        // A new run must see a change, or `.translationTask` does not fire for the same language twice.
        translationConfig = nil
        await Task.yield()
        translationConfig = TranslationSession.Configuration(source: source, target: target.language)
    }

    /// Runs inside `.translationTask`: asks for the pack if needed, then translates line by line.
    @MainActor func runTranslation(_ session: TranslationSession, lines: [String], target: TranslationTarget) async {
        do {
            try await session.prepareTranslation()
            translation = .working(target.menuName)
            let requests = lines.enumerated().map { TranslationSession.Request(sourceText: $1, clientIdentifier: String($0)) }
            let responses = try await session.translations(from: requests)
            let ordered = responses.sorted { (Int($0.clientIdentifier ?? "") ?? 0) < (Int($1.clientIdentifier ?? "") ?? 0) }
            translation = .done(target.menuName, text: ordered.map(\.targetText).joined(separator: "\n"))
        } catch {
            translation = .failed("The translation did not finish. Check that the language pack is downloaded, then try again.")
        }
    }
}
