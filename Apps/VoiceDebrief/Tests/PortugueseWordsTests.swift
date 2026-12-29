import Foundation
import Testing
@testable import VoiceDebrief

/// The Portuguese of the first screens, read from the built app. The tests themselves run with the app in English.
struct PortugueseWordsTests {
    private static func portuguese() throws -> Bundle {
        let path = try #require(Bundle.main.path(forResource: "pt-PT", ofType: "lproj"), "The app holds no pt-PT.lproj")
        return try #require(Bundle(path: path))
    }

    /// A language the app does not have must fall to English, never to Portuguese.
    @Test(arguments: [("en-US", "en"), ("en-GB", "en"), ("fr-FR", "en"), ("es-ES", "en"), ("pt-PT", "pt")])
    func eachDeviceLanguageGetsItsWords(device: String, app: String) throws {
        let chosen = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: [device])
        #expect(try #require(chosen.first).hasPrefix(app), "\(device): \(chosen) of \(Bundle.main.localizations)")
    }

    @Test func theAppReadsItsOwnLanguage() {
        #expect(AppWords.language(of: ["pt-PT"]) == .pt)
        #expect(AppWords.language(of: ["en-GB"]) == .en)
        #expect(AppWords.language(of: []) == .en)
    }

    @Test(arguments: [("Record", "Gravar"), ("Notes", "Notas"), ("Settings", "Definições"),
                      ("Start recording", "Começar a gravar"), ("Transcribing", "A transcrever"),
                      ("ask.when.lastWeek", "da semana passada")])
    func wordsAreInTheBuiltApp(english: String, wanted: String) throws {
        #expect(try Self.portuguese().localizedString(forKey: english, value: nil, table: nil) == wanted)
    }

    /// The keys the code makes must be the keys in the table, with names and numbers in their places.
    @Test func namesAndNumbersGoInTheirPlaces() throws {
        let bundle = try Self.portuguese()
        let shown = 5, total = 12, name = "Maria", device = "iPad", when = "de ontem", scope = " neste projeto"
        #expect(String(localized: "\(shown) of \(total) lines are shown.", bundle: bundle) == "Frases mostradas: 5 de 12.")
        #expect(String(localized: "Sent to \(name) when you stop. A copy stays on this \(device).", bundle: bundle)
                == "Enviada para Maria quando parar. Fica uma cópia neste iPad.")
        #expect(String(localized: "ask.none.day", defaultValue: "No note from \(when)\(scope).", bundle: bundle)
                == "Não há notas de ontem neste projeto.")
        #expect(String(localized: "Notes from \(name) about: \(scope)", bundle: bundle) == "Notas de Maria sobre:  neste projeto")
        #expect(String(localized: "\("A"), which passes it to \("B")'s \("C") through \("D")", bundle: bundle)
                == "A, que o passa ao C, da B, através de D")
    }

    @Test func whyTheMicrophoneIsAskedForIsInPortuguese() throws {
        let words = try Self.portuguese().localizedString(forKey: "NSMicrophoneUsageDescription", value: nil, table: "InfoPlist")
        #expect(words.contains("grava a sua nota de voz"))
        #expect((Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String)?.hasPrefix("VoiceDebrief records") == true)
    }

    @Test func aHeadingIsShownInPortugueseAndTheDebriefKeepsItsOwn() {
        #expect(AppWords.heading("Key points", in: .pt) == "Pontos principais")
        #expect(AppWords.heading("Actions", in: .pt) == "Ações")
        #expect(AppWords.heading("Something else", in: .pt) == "Something else")
        #expect(AppWords.heading("Key points", in: .en) == "Key points")
        // The tasks are found by the heading as it was written.
        #expect(DebriefMarkdown.isActionsHeading("Actions"))
    }

    @Test func helpNamesAButtonAsTheScreenDoes() throws {
        let bundle = try Self.portuguese()
        func shown(_ text: String) -> String {
            HelpNames.onScreen(text) { bundle.localizedString(forKey: $0, value: $0, table: nil) }
        }
        #expect(shown("Em Record, toque em Start recording e fale.") == "Em Gravar, toque em Começar a gravar e fale.")
        #expect(shown("Em Settings, toque em Share logs.") == "Em Definições, toque em Share logs.")
        #expect(shown("Toque em Share e depois em Share in another language.")
                == "Toque em Partilhar e depois em Partilhar noutro idioma.")
        #expect(shown("Leia o Recorder e o Notesbook.") == "Leia o Recorder e o Notesbook.")
        // With the app in English, Help is as it was.
        #expect(HelpNames.onScreen("Em Record, toque em Pause.") == "Em Record, toque em Pause.")
    }
}
