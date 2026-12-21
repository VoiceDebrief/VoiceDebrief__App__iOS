import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Spoken help")
struct HelpBookTests {
    @Test func thereAreAboutFortyAnswersWithUniqueIds() {
        #expect(HelpBook.all.count >= 40)
        #expect(Set(HelpBook.all.map(\.id)).count == HelpBook.all.count)
    }

    @Test func eachAnswerIsShortEnoughToBeReadAloud() {
        for item in HelpBook.all {
            let words = item.answer.split(separator: " ").count
            #expect(words >= 8 && words <= 50, "\(item.id) has \(words) words")
            #expect(!item.answer.contains("—"), "\(item.id) has an em-dash")
        }
    }

    @Test func eachQuestionFindsItselfFirst() {
        for item in HelpBook.all {
            #expect(HelpBook.best(for: item.question).first?.id == item.id, "\(item.id)")
        }
    }

    @Test func wordEndingsDoNotMatter() {
        #expect(HelpBook.best(for: "pausing a recording").first?.id == "pause")
        #expect(HelpBook.best(for: "delete a note").first?.id == "delete")
    }

    @Test func aFewPlainQuestionsReachTheRightAnswer() {
        #expect(HelpBook.best(for: "how do I send a picture").first?.id == "picture")
        #expect(HelpBook.best(for: "what is a vault").first?.id == "vault")
        #expect(HelpBook.best(for: "can I use it offline").first?.id == "online")
        #expect(HelpBook.best(for: "fix a wrong word").first?.id == "fixword")
    }

    @Test func nothingIsInventedForNonsense() {
        #expect(HelpBook.best(for: "xyzzy").isEmpty)
        #expect(HelpBook.best(for: "   ").isEmpty)
        #expect(HelpBook.best(for: "how do I").isEmpty)
    }

    @Test func atMostThreeAreOffered() {
        #expect(HelpBook.best(for: "note").count <= 3)
    }

    @Test func theDestinationsAreNamedTogether() {
        for item in HelpBook.all { #expect((item.opens == nil) == (item.opensLabel == nil), "\(item.id)") }
    }
}
