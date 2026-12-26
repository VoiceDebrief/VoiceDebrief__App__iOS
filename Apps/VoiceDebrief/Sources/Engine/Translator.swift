import Foundation
import Observation
import Translation

/// One translation at a time for one view. The view runs `run` inside `.translationTask(configuration)`,
/// which is where the framework hands out its session. Nothing is stored.
@MainActor
@Observable
final class Translator {
    enum Phase: Equatable {
        case idle
        /// The language pack is not on the device; the system asks before downloading it.
        case needsPack
        case working
        case done
        case failed(String)
    }

    private(set) var phase = Phase.idle
    private(set) var job: TranslationJob?
    private(set) var answers: [String: String] = [:]
    var configuration: TranslationSession.Configuration?
    /// The job the configuration was set for.
    @ObservationIgnored private var ready: TranslationJob?
    /// Invented answers for the sample launches: a simulator cannot translate.
    @ObservationIgnored var preset: [String: String]?
    /// True on a note's page, which translates without being asked: the system's download question is then
    /// brought up by itself once for a pair of languages, and after that only from the button.
    private let asksOnce: Bool

    init(asksOnce: Bool = false) {
        self.asksOnce = asksOnce
    }

    /// True when what `wanted` asks for is here, or nothing is asked.
    func has(_ wanted: TranslationJob?) -> Bool {
        guard let wanted, !wanted.texts.isEmpty else { return true }
        return job == wanted && phase == .done
    }

    func start(_ next: TranslationJob?, byHand: Bool = false) async {
        if next == job, next != nil, phase != .idle { return }
        // Less of the same, already translated (a switch turned off, the subject typed): nothing to ask again.
        if let next, let job, phase == .done, next.source == job.source, next.target == job.target,
           next.texts.allSatisfy({ answers[$0] != nil }) {
            self.job = next
            return
        }
        job = next
        ready = nil
        answers = [:]
        guard let next, !next.texts.isEmpty else {
            phase = .idle
            return
        }
        if let preset {
            for text in next.texts { answers[text] = preset[text] ?? text }
            phase = .done
            return
        }
        phase = .working
        let source = Locale(identifier: next.source).language
        let wanted = LanguageList.shared.target(next.target)
        let target = wanted.language
        let status = await LanguageAvailability().status(from: source, to: target)
        guard job == next else { return }
        switch status {
        case .unsupported:
            phase = .failed("This device cannot translate from \(LocaleNames.language(next.source)) to \(wanted.menuName). You can still use the original.")
            return
        case .supported:
            phase = .needsPack
            if asksOnce {
                let pair = "\(next.source)>\(wanted.id)"
                if !byHand, PackAsks().contains(pair) { return }
                PackAsks().add(pair)
            }
        default:
            phase = .working
        }
        ready = next
        if let current = configuration, current.source == source, current.target == target {
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(source: source, target: target)
        }
    }

    func retry() async {
        let again = job
        job = nil
        await start(again, byHand: true)
    }

    func run(_ session: TranslationSession) async {
        guard let asked = ready else { return }
        do {
            try await session.prepareTranslation()
            guard asked == job else { return }
            phase = .working
            let requests = asked.texts.enumerated().map {
                TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
            }
            let responses = try await session.translations(from: requests)
            guard asked == job else { return }
            var made: [String: String] = [:]
            for response in responses {
                if let index = response.clientIdentifier.flatMap({ Int($0) }), asked.texts.indices.contains(index) {
                    made[asked.texts[index]] = response.targetText
                }
            }
            answers = made
            phase = .done
        } catch {
            guard asked == job else { return }
            // Not run again when the view comes back, which would bring the download question up again.
            ready = nil
            // Declined on a note's page: the button to download stays.
            if asksOnce, phase == .needsPack { return }
            phase = .failed("The translation did not finish. Check that the language pack is downloaded, then try again. You can still use the original.")
        }
    }
}

/// The pairs of languages a note's page has already asked the system to download.
struct PackAsks {
    static let key = "vd.translationPacksAsked"
    var defaults = UserDefaults.standard

    func contains(_ pair: String) -> Bool { defaults.stringArray(forKey: Self.key)?.contains(pair) == true }

    func add(_ pair: String) {
        if !contains(pair) { defaults.set((defaults.stringArray(forKey: Self.key) ?? []) + [pair], forKey: Self.key) }
    }
}

/// The languages offered: the three, then those the device reports.
@MainActor
@Observable
final class LanguageList {
    static let shared = LanguageList()

    private(set) var targets = TranslationTarget.base

    func load() async {
        let reported = await LanguageAvailability().supportedLanguages.map(\.maximalIdentifier)
        targets = TranslationTarget.offered(reported: reported)
    }

    /// A language by id, listed or not (a contact's choice made on another day).
    func target(_ id: String) -> TranslationTarget {
        targets.first { $0.id == id } ?? TranslationTarget(id: id, localeId: id)
    }
}

/// The language each person is written to in: a contact by their lane link, a kept address by its entry's id.
/// It is a file of its own on this device, so no contact link or QR code can carry it.
@MainActor
@Observable
final class LanguageBook {
    static let shared: LanguageBook = {
        if let file = LaunchOptions.sampleFile("contact-languages.json") { return LanguageBook(file: file) }
        return LanguageBook()
    }()

    let file: URL
    private(set) var languages: [String: String] = [:]

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "contact-languages.json")
    }

    init(file: URL = LanguageBook.defaultFile) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            languages = saved
        }
    }

    func language(for key: String) -> String? { languages[key] }

    /// Nil or empty takes the choice off.
    func set(_ language: String?, for key: String) {
        let next = language.flatMap { $0.isEmpty ? nil : $0 }
        guard languages[key] != next else { return }
        languages[key] = next
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(languages).write(to: file, options: .atomic)
    }
}
