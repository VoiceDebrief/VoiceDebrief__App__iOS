import Foundation
import Testing
@testable import VoiceDebrief

/// What is shown as the app opens: the welcome once, and nothing about the online debrief.
@Suite("What opens with the app")
struct OnlineDebriefPageTests {
    /// Whatever was agreed to before: a yes to earlier words lapses and waits for a press (`LapsedYesTests`).
    @Test func onlyTheWelcomeOpensByItselfAndOnce() {
        #expect(WelcomeOpening.due(welcomed: false) == .welcome)
        #expect(WelcomeOpening.due(welcomed: true) == nil)
    }

    @Test func aPressAfterALapsedYesIsANewYes() throws {
        let defaults = try #require(UserDefaults(suiteName: "vd.test.page.old"))
        defaults.removePersistentDomain(forName: "vd.test.page.old")
        defaults.set(true, forKey: OnlineDebriefConsent.enabledKey)
        defaults.set(OnlineDebriefFacts.consentVersion - 1, forKey: OnlineDebriefConsent.versionKey)
        #expect(!OnlineDebriefConsent.isCurrent(defaults))
        #expect(OnlineDebriefConsent.since(defaults) == nil)
        OnlineDebriefConsent.accept(defaults)
        #expect(OnlineDebriefConsent.isCurrent(defaults))
        #expect(OnlineDebriefConsent.since(defaults) != nil)
        OnlineDebriefConsent.withdraw(defaults)
        #expect(!OnlineDebriefConsent.isCurrent(defaults))
    }

    @Test func theWelcomeSaysWhatThisDeviceCanDo() {
        #expect(DebriefReach.ready.welcomeLine(device: "iPhone") == "You get a debrief, a short summary, written on this iPhone.")
        #expect(DebriefReach.localModel.welcomeLine(device: "iPad") == DebriefReach.ready.welcomeLine(device: "iPad"))
        #expect(DebriefReach.online.welcomeLine(device: "iPad").contains("online"))
        #expect(DebriefReach.notOnThisDevice.welcomeLine(device: "iPad").contains("has a button that writes it online"))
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
