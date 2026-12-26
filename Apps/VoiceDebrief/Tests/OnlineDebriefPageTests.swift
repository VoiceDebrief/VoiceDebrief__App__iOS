import Foundation
import Testing
@testable import VoiceDebrief

/// When the one page about the online debrief is shown.
@Suite("The page that asks about online debriefs")
struct OnlineDebriefPageTests {
    private func fresh(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func onlyWhereAppleIntelligenceCannotBeHad() {
        let defaults = fresh("vd.test.page.reach")
        #expect(OnlineDebriefConsent.needsPage(reach: .notOnThisDevice, defaults))
        for reach in [DebriefReach.ready, .switchedOff, .downloading, .unavailable] {
            #expect(!OnlineDebriefConsent.needsPage(reach: reach, defaults))
        }
    }

    @Test func anAnswerIsNotAskedForAgain() {
        let yes = fresh("vd.test.page.yes")
        OnlineDebriefConsent.accept(yes)
        #expect(!OnlineDebriefConsent.needsPage(reach: .notOnThisDevice, yes))
        // Switched off in Settings afterwards.
        OnlineDebriefConsent.withdraw(yes)
        #expect(!OnlineDebriefConsent.needsPage(reach: .notOnThisDevice, yes))
        // "Not now" on an install that had never answered.
        let no = fresh("vd.test.page.no")
        OnlineDebriefConsent.withdraw(no)
        #expect(!OnlineDebriefConsent.needsPage(reach: .notOnThisDevice, no))
        #expect(!OnlineDebriefConsent.isCurrent(no))
    }

    @Test func aYesToEarlierWordsSeesThePageOnceMore() {
        let defaults = fresh("vd.test.page.old")
        defaults.set(true, forKey: OnlineDebriefConsent.enabledKey)
        defaults.set(OnlineDebriefFacts.consentVersion - 1, forKey: OnlineDebriefConsent.versionKey)
        #expect(OnlineDebriefConsent.needsPage(reach: .notOnThisDevice, defaults))
        OnlineDebriefConsent.accept(defaults)
        #expect(!OnlineDebriefConsent.needsPage(reach: .notOnThisDevice, defaults))
    }

    @Test func recordSaysNothingWhereAppleIntelligenceCannotBeHad() {
        #expect(!DebriefReach.notOnThisDevice.saidOnRecord)
        #expect(DebriefReach.switchedOff.saidOnRecord)
        #expect(DebriefReach.downloading.saidOnRecord)
        #expect(!DebriefReach.ready.saidOnRecord)
        #expect(!DebriefReach.online.saidOnRecord)
    }
}
