import Testing
@testable import VoiceDebrief

/// The live words while recording, as the owner's iPad showed them on 18 December 2026.
@Suite("Live words")
struct LiveTextTests {
    @Test func theTagsForFillersAreNotShown() {
        #expect(LiveText.cleaned("Hi, I'm testing this. Can you read? #HM me, Claude #um. So I want")
                == "Hi, I'm testing this. Can you read? me, Claude. So I want")
    }

    @Test func aTagAtTheStartLeavesNoSpace() {
        #expect(LiveText.cleaned("#um so we start") == "so we start")
    }

    @Test func aVolatilePartKeepsItsLeadingSpace() {
        #expect(LiveText.cleaned(" and then #uh more") == " and then more")
    }

    @Test func aHashBeforeANumberIsKept() {
        #expect(LiveText.cleaned("Room #3 is free") == "Room #3 is free")
        #expect(LiveText.cleaned("No tags here.") == "No tags here.")
    }
}
