import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Text styles and fixed words")
struct TextStyleTests {
    let heard = "so i think we should meet at 3.5 hours, tomorrow. is that ok"

    @Test func workHasCapitalsAndFullPunctuation() {
        #expect(TextStyle.work.apply(heard) == "So I think we should meet at 3.5 hours, tomorrow. Is that ok.")
    }

    @Test func friendsKeepsCapitalsAndDropsLightPunctuation() {
        #expect(TextStyle.friends.apply("hello, i'm late. is that ok?") == "Hello I'm late. Is that ok?")
        #expect(TextStyle.friends.apply("see you soon.") == "See you soon")
    }

    @Test func quickHasNoCapitalsAndNoPunctuation() {
        #expect(TextStyle.quick.apply("Hello, I'm late. Is that OK? 3.5 hours!") == "hello i'm late is that ok 3.5 hours")
    }

    @Test func emptyStaysEmpty() {
        for style in TextStyle.allCases { #expect(style.apply("   ") == "") }
    }

    @Test func fixesReplaceWholeWordsOnly() {
        #expect(Corrections.apply("the vote and the voter", fixes: ["vote": "Voxt"]) == "the Voxt and the voter")
        #expect(Corrections.apply("Vote now", fixes: ["vote": "Voxt"]) == "Voxt now")
    }

    @Test func wordsToTapAreUniqueAndPlain() {
        #expect(Corrections.words(in: "Well, #um well the vote.") == ["Well", "the", "vote"])
    }

    @Test func aNoteShowsItsFixesAndStyleButStoresTheOriginal() {
        var run = DebriefRun(source: "Recorded here", localeId: "en-GB")
        run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 900, text: "#um hello vote"),
                                                              TranscriptLine(startMs: 900, endMs: 1800, text: "see you")])
        var note = Note(id: "n", createdAt: Date(timeIntervalSince1970: 0), run: run, audioName: nil, processing: false)
        note.fixes = ["vote": "Voxt"]
        #expect(note.transcriptText(style: .quick) == "hello voxt\nsee you")
        #expect(note.transcriptText(style: .work) == "Hello Voxt.\nSee you.")
        #expect(note.run.transcript?.lines.first?.text == "#um hello vote")
    }
}
