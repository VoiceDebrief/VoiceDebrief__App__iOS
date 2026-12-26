import Testing
import UIKit
@testable import VoiceDebrief

@Suite("Appearance")
@MainActor
struct AppearanceTests {
    @Test func systemIsTheDefaultAndLeavesTheDeviceToSay() {
        #expect(Appearance.allCases.first == .system)
        #expect(Appearance.system.style == .unspecified)
        #expect(Appearance.light.style == .light)
        #expect(Appearance.dark.style == .dark)
        // What is stored.
        #expect(Appearance(rawValue: "dark") == .dark)
    }

    @Test func theChoiceIsSetOnTheWindowAndTakenBack() {
        let window = UIWindow()
        let probe = AppearanceSetter.Probe()
        probe.style = .dark
        window.addSubview(probe)
        #expect(window.overrideUserInterfaceStyle == .dark)
        probe.style = .unspecified
        #expect(window.overrideUserInterfaceStyle == .unspecified)
    }
}
