import Foundation

/// The language the app's own words are shown in. The words themselves are in `Resources/Localizable.xcstrings`,
/// by their English; a word with no Portuguese there shows in English. Following the device is the system's
/// work: nothing here chooses. European Portuguese only, and no native speaker has checked it.
enum AppWords {
    /// What the system chose for the app: the device's languages, or the app's own in the Settings app.
    static let language: HelpLanguage = language(of: Bundle.main.preferredLocalizations)

    static func language(of localizations: [String]) -> HelpLanguage {
        localizations.first?.lowercased().hasPrefix("pt") == true ? .pt : .en
    }

    /// Words known only as the app runs, such as what the engine says it is doing: the code goes on comparing
    /// the English, and only what is drawn passes here.
    static func shown(_ english: String) -> String {
        Bundle.main.localizedString(forKey: english, value: english, table: nil)
    }

    /// A debrief's heading. The debrief itself, and what leaves the app, keep the heading as it was written.
    static func heading(_ written: String, in language: HelpLanguage = AppWords.language) -> String {
        guard language != .en else { return written }
        let key = written.lowercased().trimmingCharacters(in: .whitespaces)
        return TranslationWords.of(language.rawValue)?.headings[key] ?? written
    }

    /// Who a task is for. "You" is the code's own word for the person.
    static func who(_ owner: String) -> String {
        owner == "You" ? String(localized: "task.you", defaultValue: "You") : owner
    }
}

/// The Portuguese Help is written with the buttons' English names. Where the app shows a button in Portuguese,
/// Help names it so: both read the same table, so they cannot differ. On an app shown in English nothing changes.
enum HelpNames {
    /// The names Help uses. Those with no Portuguese are here where they hold a shorter one that has
    /// ("Share logs" holds "Share"), so that a name is never half translated.
    static let all: [String] = [
        "Record", "Notes", "Settings", "Start recording", "Stop and debrief", "Stop and transcribe",
        "Stop and send to", "Pause", "Carry on", "Discard", "Just me", "For", "Import", "Choose an audio file",
        "Paste screenshot", "Choose picture", "Recent", "Not transcribed", "Transcribe now",
        "Transcribe and debrief again", "Transcribe again", "Write the debrief again", "Write the debrief",
        "Get a summary", "Search or ask your notes", "Ask", "Play from here", "Person", "Your week",
        "New project", "Select notes", "Add to project", "Delete note", "Edit title", "Save",
        "Use the automatic title", "Listen to yesterday", "Listen", "Share", "Share in another language", "Email",
        "Translate", "Save to vault", "Add", "Sent to", "Not sent", "Add a person", "Fix a word", "Make an infographic",
        "Project: none",
        "Share logs", "Share this report", "Activity log and Share logs", "Open the share sheet",
    ]

    private static let pattern: NSRegularExpression? = {
        let names = all.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }
        return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(?:\(names.joined(separator: "|")))(?![\\p{L}\\p{N}])")
    }()

    static func onScreen(_ text: String, shown: (String) -> String = AppWords.shown) -> String {
        guard let pattern else { return text }
        var out = text
        let whole = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: whole).reversed() {
            guard let range = Range(match.range, in: text), let place = Range(match.range, in: out) else { continue }
            out.replaceSubrange(place, with: shown(String(text[range])))
        }
        return out
    }
}
