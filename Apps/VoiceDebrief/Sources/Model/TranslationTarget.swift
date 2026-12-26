import Foundation

/// A language a note can be translated into on the device (Apple's Translation framework). The note itself
/// is never changed. Three are always listed; the others are those the device reports (`LanguageList`).
struct TranslationTarget: Identifiable, Hashable, Sendable {
    /// "en", "pt", "es", "fr", "zh-Hans": a language, with no country.
    let id: String
    /// What the framework is asked for.
    let localeId: String

    static let english = TranslationTarget(id: "en", localeId: "en-GB")
    static let portuguese = TranslationTarget(id: "pt", localeId: "pt-PT")
    static let spanish = TranslationTarget(id: "es", localeId: "es-ES")
    static let base = [english, portuguese, spanish]

    var language: Locale.Language { Locale.Language(identifier: localeId) }

    /// The name shown in a menu, in the language itself. No country is named: which kind of a language the
    /// framework writes (Portuguese of Portugal or of Brazil) is not something the app can tell.
    var menuName: String {
        switch id {
        case "en": return "English"
        case "pt": return "Português"
        case "es": return "Español"
        default:
            let name = Locale(identifier: id).localizedString(forIdentifier: id) ?? id
            return name.prefix(1).uppercased() + name.dropFirst()
        }
    }

    /// The language of a locale, with no country; Chinese keeps its script.
    static func id(ofLocale localeId: String) -> String {
        let language = Locale.Language(identifier: localeId)
        guard let code = language.languageCode?.identifier else { return localeId }
        guard code == "zh" else { return code }
        let traditional = ["TW", "HK", "MO"].contains(language.region?.identifier ?? "")
        return "zh-" + (language.script?.identifier ?? (traditional ? "Hant" : "Hans"))
    }

    /// True when the note was spoken in this language already, so translating would do nothing.
    func isSameLanguage(asNoteLocale noteLocaleId: String) -> Bool {
        Self.id(ofLocale: noteLocaleId) == id
    }

    /// The three, then every other language reported, by name. `reported` are full identifiers ("pt-Latn-BR").
    static func offered(reported: [String]) -> [TranslationTarget] {
        let byLanguage = Dictionary(grouping: reported.sorted(), by: { Self.id(ofLocale: $0) })
        let three = base.map { target -> TranslationTarget in
            guard let found = byLanguage[target.id], let first = found.first else { return target }
            let wanted = target.language.region?.identifier
            let same = found.contains { Locale.Language(identifier: $0).region?.identifier == wanted }
            return same ? target : TranslationTarget(id: target.id, localeId: first)
        }
        let others = byLanguage
            .filter { entry in !base.contains { $0.id == entry.key } }
            .compactMap { id, found -> TranslationTarget? in
                let likely = Locale.Language(identifier: id).maximalIdentifier
                guard let pick = found.first(where: { $0 == likely }) ?? found.first else { return nil }
                return TranslationTarget(id: id, localeId: pick)
            }
            .sorted { $0.menuName.localizedCaseInsensitiveCompare($1.menuName) == .orderedAscending }
        return three + others
    }
}

/// The setting "Read debriefs in": empty for as spoken, or a language's id.
enum ReadLanguage {
    static let key = "vd.readDebriefsIn"

    /// The language to show a note's debrief in; nil when it is shown as it was written.
    static func target(setting: String, noteLocaleId: String) -> String? {
        setting.isEmpty || setting == TranslationTarget.id(ofLocale: noteLocaleId) ? nil : setting
    }
}

/// The language one email or share goes in, and whether it came from what is remembered for a person.
struct SendLanguage: Equatable, Sendable {
    /// Empty for as written.
    var id = ""
    private(set) var remembered = false

    /// Chosen by hand.
    mutating func pick(_ next: String) {
        id = next
        remembered = false
    }

    /// A person's remembered language takes over. Without one, a language picked by hand stays, and one
    /// that was the previous person's goes.
    mutating func personChosen(remembered theirs: String?) {
        if let theirs {
            id = theirs
            remembered = true
        } else if remembered {
            pick("")
        }
    }
}

/// Where a translation of a note's transcript is: shown under the transcript, kept only on screen.
enum TranslationState: Equatable {
    case idle
    /// The language pack is not on the device; the system asks before downloading it.
    case needsPack(String)
    case working(String)
    case done(String, text: String)
    case failed(String)
}
