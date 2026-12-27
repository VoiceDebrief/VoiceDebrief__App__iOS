import Foundation
import Testing
@testable import VoiceDebrief

/// What is shown as the app opens: the welcome, or the page about the online debrief.
@Suite("The welcome and the page that asks about online debriefs")
struct OnlineDebriefPageTests {
    private func fresh(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A yes to earlier words, as an install that agreed before they changed has it.
    private func lapsed(_ name: String) -> UserDefaults {
        let defaults = fresh(name)
        defaults.set(true, forKey: OnlineDebriefConsent.enabledKey)
        defaults.set(OnlineDebriefFacts.consentVersion - 1, forKey: OnlineDebriefConsent.versionKey)
        return defaults
    }

    @Test func aNewInstallGetsTheWelcomeAndNoQuestionOnAnyDevice() {
        let defaults = fresh("vd.test.page.new")
        for reach in [DebriefReach.ready, .notOnThisDevice, .switchedOff, .downloading, .unavailable] {
            #expect(WelcomeOpening.due(welcomed: false, reach: reach, defaults) == .welcome)
            #expect(!OnlineDebriefConsent.needsPage(reach: reach, defaults))
        }
    }

    @Test func anInstallThatSawTheWelcomeSeesNoneAgainAndKeepsItsAnswer() {
        let never = fresh("vd.test.page.never")
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, never) == nil)
        let yes = fresh("vd.test.page.yes")
        OnlineDebriefConsent.accept(yes)
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, yes) == nil)
        #expect(OnlineDebriefConsent.isCurrent(yes))
        // Switched off in Settings afterwards.
        OnlineDebriefConsent.withdraw(yes)
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, yes) == nil)
    }

    @Test func aYesToEarlierWordsSeesThePageOnceMoreWhereAppleIntelligenceCannotBeHad() {
        let defaults = lapsed("vd.test.page.old")
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, defaults) == .askAgain)
        for reach in [DebriefReach.ready, .switchedOff, .downloading, .unavailable] {
            #expect(WelcomeOpening.due(welcomed: true, reach: reach, defaults) == nil)
        }
        OnlineDebriefConsent.accept(defaults)
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, defaults) == nil)
    }

    @Test func notNowIsWrittenDownAndNotAskedAgain() {
        let never = fresh("vd.test.page.no")
        OnlineDebriefConsent.decline(never)
        #expect(never.object(forKey: OnlineDebriefConsent.enabledKey) != nil)
        #expect(!OnlineDebriefConsent.isCurrent(never))
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, never) == nil)
        let old = lapsed("vd.test.page.no.old")
        OnlineDebriefConsent.decline(old)
        #expect(WelcomeOpening.due(welcomed: true, reach: .notOnThisDevice, old) == nil)
    }

    @Test func notNowDoesNotTakeBackAYesAlreadyGiven() {
        let defaults = fresh("vd.test.page.both")
        OnlineDebriefConsent.accept(defaults)
        OnlineDebriefConsent.decline(defaults)
        #expect(OnlineDebriefConsent.isCurrent(defaults))
    }

    @Test func theWelcomeSaysWhatThisDeviceCanDo() {
        #expect(DebriefReach.ready.welcomeLine(device: "iPhone") == "You get a debrief, a short summary, written on this iPhone.")
        #expect(DebriefReach.localModel.welcomeLine(device: "iPad") == DebriefReach.ready.welcomeLine(device: "iPad"))
        #expect(DebriefReach.online.welcomeLine(device: "iPad").contains("online"))
        #expect(DebriefReach.notOnThisDevice.welcomeLine(device: "iPad").contains("asks you first"))
        #expect(DebriefReach.switchedOff.welcomeLine(device: "iPad").contains("switch on Apple Intelligence"))
        #expect(DebriefReach.downloading.welcomeLine(device: "iPad").contains("downloaded"))
        #expect(DebriefReach.unavailable.welcomeLine(device: "iPad").contains("right now"))
        for reach in [DebriefReach.ready, .localModel, .online, .notOnThisDevice, .switchedOff, .downloading, .unavailable] {
            #expect(reach.welcomeLine(device: "iPhone").lowercased().contains("debrief"))
        }
    }

    @Test func recordSaysNothingWhereAppleIntelligenceCannotBeHad() {
        #expect(!DebriefReach.notOnThisDevice.saidOnRecord)
        #expect(DebriefReach.switchedOff.saidOnRecord)
        #expect(DebriefReach.downloading.saidOnRecord)
        #expect(!DebriefReach.ready.saidOnRecord)
        #expect(!DebriefReach.online.saidOnRecord)
    }
}
