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

    @Test func aPageLeavesRoomForTheTalkButton() {
        // Raised over a tab bar: the bar is already outside the page.
        #expect(TalkButtonPlace.room(height: 148, raised: true) == 107)
        #expect(TalkButtonPlace.room(height: 74, raised: false) == 82)
        #expect(TalkButtonPlace.room(height: 0, raised: true) == 8)
        #expect(TalkButtonPlace.bottomPadding(raised: true) > TalkButtonPlace.bottomPadding(raised: false))
    }
}
