import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Translation targets")
struct TranslationTargetTests {
    @Test func offersEnglishPortugueseAndSpanish() {
        #expect(TranslationTarget.allCases.map(\.rawValue) == ["en-GB", "pt-PT", "es-ES"])
    }

    @Test func aNoteInTheSameLanguageCannotBeTranslatedIntoIt() {
        #expect(TranslationTarget.english.isSameLanguage(asNoteLocale: "en-US"))
        #expect(TranslationTarget.portuguese.isSameLanguage(asNoteLocale: "pt-BR"))
        #expect(!TranslationTarget.spanish.isSameLanguage(asNoteLocale: "pt-PT"))
    }
}
