import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Translation targets")
struct TranslationTargetTests {
    @Test func offersEnglishPortugueseAndSpanish() {
        #expect(TranslationTarget.base.map(\.localeId) == ["en-GB", "pt-PT", "es-ES"])
        #expect(TranslationTarget.base.map(\.menuName) == ["English", "Português", "Español"])
    }

    @Test func aNoteInTheSameLanguageCannotBeTranslatedIntoIt() {
        #expect(TranslationTarget.english.isSameLanguage(asNoteLocale: "en-US"))
        #expect(TranslationTarget.portuguese.isSameLanguage(asNoteLocale: "pt-BR"))
        #expect(!TranslationTarget.spanish.isSameLanguage(asNoteLocale: "pt-PT"))
    }

    @Test func theDevicesLanguagesAreAddedAfterTheThree() {
        let offered = TranslationTarget.offered(reported: ["pt-Latn-BR", "en-Latn-US", "en-Latn-GB", "fr-Latn-FR", "zh-Hant-TW", "zh-Hans-CN"])
        #expect(Array(offered.prefix(3).map(\.id)) == ["en", "pt", "es"])
        #expect(Set(offered.dropFirst(3).map(\.id)) == ["fr", "zh-Hans", "zh-Hant"])
        // The framework is asked for what it reports: here only Brazilian Portuguese.
        #expect(offered[1].localeId == "pt-Latn-BR")
        #expect(offered[0].localeId == "en-GB")
        #expect(offered[1].menuName == "Português")
    }

    @Test func debriefsAreReadAsSpokenUnlessAnotherLanguageIsChosen() {
        #expect(ReadLanguage.target(setting: "", noteLocaleId: "pt-PT") == nil)
        #expect(ReadLanguage.target(setting: "pt", noteLocaleId: "pt-BR") == nil)
        #expect(ReadLanguage.target(setting: "en", noteLocaleId: "pt-PT") == "en")
    }
}
