import CoreGraphics
import Testing
@testable import VoiceDebrief

struct RecordingScreenTests {
    @Test func theTimerReadsAsMinutesAndSeconds() {
        #expect(RecordingText.timer(0) == "00:00")
        #expect(RecordingText.timer(42.9) == "00:42")
        #expect(RecordingText.timer(3_723) == "1:02:03")
        #expect(RecordingText.timer(-1) == "00:00")
    }

    @Test func voiceOverIsGivenATimeThatDoesNotChangeEverySecond() {
        #expect(RecordingText.spokenSeconds(9.9, paused: false) == 0)
        #expect(RecordingText.spokenSeconds(83, paused: false) == 80)
        #expect(RecordingText.spokenSeconds(89.9, paused: false) == 80)
        // Paused, it stands still and is said exactly.
        #expect(RecordingText.spokenSeconds(83.4, paused: true) == 83)
    }

    @Test func theStateIsSaidInWords() {
        #expect(RecordingText.status(paused: false, silent: false) == "Recording")
        #expect(RecordingText.status(paused: false, silent: true) == "Recording, but no sound")
        #expect(RecordingText.status(paused: true, silent: true) == "Paused")
    }

    @Test func withLittleRoomOnlyTheButtonsStayPinned() {
        func cramped(_ height: CGFloat, typing: Bool = false, accessibility: Bool = false, compact: Bool = false,
                     large: Bool = false, silent: Bool = false, paused: Bool = false) -> Bool {
            RecordingLayout.cramped(pageHeight: height, typing: typing, accessibilitySize: accessibility,
                                    compactHeight: compact, largeText: large, silent: silent,
                                    paused: paused)
        }
        #expect(!cramped(0))
        #expect(!cramped(660))
        #expect(cramped(554))
        #expect(cramped(660, typing: true))
        #expect(cramped(900, accessibility: true))
        #expect(cramped(900, compact: true))
        #expect(cramped(660, large: true))
        #expect(cramped(660, silent: true))
        #expect(cramped(660, paused: true))
        #expect(!cramped(720, paused: true))
        #expect(!cramped(1_000, large: true, silent: true))
    }

    @Test func thePageFollowsTheWordsUntilItIsScrolledByHand() {
        var follow = LiveFollow()
        // The page's own scrolling comes to rest, and words leave view: still following.
        follow.endOfWords(inView: false)
        follow.settled()
        #expect(follow.following)
        follow.endOfWords(inView: true)

        // A drag to the card that keeps the words in view stays where it was put.
        follow.dragged()
        follow.settled()
        #expect(!follow.following)

        // New words go out of sight; scrolling back to them takes up following again.
        follow.endOfWords(inView: false)
        follow.dragged()
        follow.settled()
        #expect(!follow.following)
        follow.dragged()
        follow.endOfWords(inView: true)
        follow.settled()
        #expect(follow.following)
    }

    @Test func aPageLeavesRoomForTheTalkButton() {
        // Raised over a tab bar: the bar is already outside the page.
        #expect(TalkButtonPlace.room(height: 148, raised: true) == 107)
        #expect(TalkButtonPlace.room(height: 148, raised: true, shortBar: true) == 124)
        #expect(TalkButtonPlace.room(height: 74, raised: false) == 82)
        #expect(TalkButtonPlace.room(height: 0, raised: true) == 8)
        #expect(TalkButtonPlace.bottomPadding(raised: true) > TalkButtonPlace.bottomPadding(raised: false))
    }
}
