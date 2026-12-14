import Foundation

/// The languages a note can be translated into on the device (Apple's Translation framework). Only
/// what the translation does not touch: the note's own transcript is never changed.
enum TranslationTarget: String, CaseIterable, Identifiable {
    case english = "en-GB"
    case portuguese = "pt-PT"
    case spanish = "es-ES"

    var id: String { rawValue }

    var language: Locale.Language { Locale(identifier: rawValue).language }

    /// The name shown in the menu, in the language itself.
    var menuName: String {
        switch self {
        case .english: "English"
        case .portuguese: "Português (Portugal)"
        case .spanish: "Español"
        }
    }

    /// True when the note was spoken in this language already, so translating would do nothing.
    func isSameLanguage(asNoteLocale noteLocaleId: String) -> Bool {
        let spoken = Locale(identifier: noteLocaleId).language.languageCode?.identifier
        return spoken == language.languageCode?.identifier
    }
}

/// Where a translation of a note is: shown under the transcript, kept only on screen.
enum TranslationState: Equatable {
    case idle
    /// The language pack is not on the device; the system asks before downloading it.
    case needsPack(String)
    case working(String)
    case done(String, text: String)
    case failed(String)
}
