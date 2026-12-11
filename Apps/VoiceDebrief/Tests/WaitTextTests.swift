import Foundation
import Testing
@testable import VoiceDebrief

struct WaitTextTests {
    let sent = Date(timeIntervalSince1970: 1_800_000_000)

    let utc = TimeZone(identifier: "UTC")!

    @Test func anUnansweredNoteSaysWhenItWentAndDoesNotCount() {
        // 1_800_000_000 is 08:00:00 UTC; the old card read "Waiting 16772m 16s" on Joey's iPad.
        #expect(WaitText.line(sent: sent, answeredAt: nil, timeZone: utc) == "Sent at 08:00, not yet read")
        #expect(WaitText.clock(sent.addingTimeInterval(61 * 60), timeZone: utc) == "09:01")
    }

    @Test func withNoAgentConnectedItSaysSo() {
        #expect(WaitText.line(sent: sent, answeredAt: nil, connected: false, timeZone: utc) == "No reply yet, connect an agent")
    }

    @Test func anAnswerSaysHowLongItTook() {
        #expect(WaitText.line(sent: sent, answeredAt: sent.addingTimeInterval(95)) == "Answered in 1m 35s")
        #expect(WaitText.line(sent: sent, answeredAt: sent.addingTimeInterval(90_000)) == "Answered in 1 day")
    }
}
