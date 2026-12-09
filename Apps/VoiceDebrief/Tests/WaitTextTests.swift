import Foundation
import Testing
@testable import VoiceDebrief

struct WaitTextTests {
    let sent = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aFreshNoteCountsInMinutesAndSeconds() {
        #expect(WaitText.line(sent: sent, answeredAt: nil, now: sent.addingTimeInterval(9)) == "Waiting 9s")
        #expect(WaitText.line(sent: sent, answeredAt: nil, now: sent.addingTimeInterval(252)) == "Waiting 4m 12s")
    }

    @Test func anOldUnansweredNoteSaysWhenItWentInsteadOfCountingForDays() {
        // The card on Joey's iPad read "Waiting 16772m 16s".
        let line = WaitText.line(sent: sent, answeredAt: nil, now: sent.addingTimeInterval(16772 * 60 + 16))
        #expect(line == "Sent 11 days ago, no answer yet")
        #expect(WaitText.line(sent: sent, answeredAt: nil, now: sent.addingTimeInterval(3 * 3600 + 300)) == "Sent 3h 5m ago, no answer yet")
    }

    @Test func anAnswerSaysHowLongItTook() {
        #expect(WaitText.line(sent: sent, answeredAt: sent.addingTimeInterval(95), now: sent.addingTimeInterval(99_999)) == "Answered in 1m 35s")
        #expect(WaitText.line(sent: sent, answeredAt: sent.addingTimeInterval(90_000), now: sent) == "Answered in 1 day")
    }
}
