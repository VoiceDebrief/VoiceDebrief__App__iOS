import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Advanced switch")
struct AdvancedModeTests {
    private func defaults() -> UserDefaults {
        let name = "vd-advanced-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func unsetReadsAsOn() {
        #expect(AdvancedMode.isOn(defaults()))
    }

    @Test func freshInstallStartsOffAndExistingUserKeepsEverything() {
        let fresh = defaults()
        AdvancedMode.seedIfNeeded(existingUser: false, defaults: fresh)
        #expect(!AdvancedMode.isOn(fresh))
        let old = defaults()
        AdvancedMode.seedIfNeeded(existingUser: true, defaults: old)
        #expect(AdvancedMode.isOn(old))
    }

    @Test func seedNeverChangesAChoice() {
        let d = defaults()
        d.set(true, forKey: AdvancedMode.key)
        AdvancedMode.seedIfNeeded(existingUser: false, defaults: d)
        #expect(AdvancedMode.isOn(d))
    }

    @Test func offHidesOnlyTheAdvancedParts() {
        for part in [RootTab.record, .library, .contacts, .guide, .settings] {
            #expect(!AdvancedMode.hides(part, advanced: false))
        }
        for part in [RootTab.vaults, .agents, .play, .inbox, .identity, .credit, .activity, .lab, .about, .words] {
            #expect(AdvancedMode.hides(part, advanced: false))
            #expect(!AdvancedMode.hides(part, advanced: true))
        }
    }

    @Test func moreListLeavesOutEmptyGroups() {
        let off = MoreHubView.visibleGroups(advanced: false).flatMap(\.tabs)
        #expect(off == [.guide, .settings])
        #expect(MoreHubView.visibleGroups(advanced: true).flatMap(\.tabs) == MoreHubView.tabs)
    }
}
