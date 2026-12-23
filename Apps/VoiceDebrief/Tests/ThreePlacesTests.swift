import Foundation
import Testing
@testable import VoiceDebrief

/// Three main places (Record, Notes, Settings); every other part is a page in Settings.
@Suite("Three main places")
@MainActor
struct ThreePlacesTests {
    /// The switch off, with a part in use, and on.
    private static let states = [Features(advanced: false), Features(advanced: false, noteToClaude: true),
                                 Features(advanced: true)]

    @Test func eachPartHasExactlyOneRoute() {
        for features in Self.states {
            let routes = RootTab.mainPlaces + SettingsLayout.all(features)
            #expect(Set(routes).count == routes.count)
            #expect(RootTab.allCases.filter { features.showsTab($0) }.allSatisfy { routes.contains($0) })
        }
        #expect(Set(RootTab.mainPlaces + SettingsLayout.all(Features(advanced: true))) == Set(RootTab.allCases))
    }

    @Test func hiddenPartsStayHiddenAndAPartInUseShows() {
        let off = Self.states[0]
        let listed = SettingsLayout.all(off)
        // The activity log is the one exception, as before: its row is there to share the logs from.
        #expect(listed.filter { !off.showsTab($0) } == [.activity])
        #expect(SettingsLayout.title(.activity, off) == "Activity log and Share logs")
        #expect(SettingsLayout.advanced(Self.states[1]) == [.inbox, .agents])
        #expect(SettingsLayout.title(.activity, Self.states[2]) == "Your activity")
    }

    @Test func aMovedPartOpensSettingsOnThatPart() {
        for part in RootTab.allCases where !RootTab.mainPlaces.contains(part) {
            #expect(part.place == .settings, "\(part.rawValue)")
            #expect(part.settingsPage == part, "\(part.rawValue)")
        }
        for part in RootTab.mainPlaces {
            #expect(part.place == part)
            #expect(part.settingsPage == nil)
        }
    }

    @Test func aSampleLaunchLandsOnItsPart() {
        for screen in LaunchScreen.allCases {
            #expect(RootTab.mainPlaces.contains(screen.tab.place))
        }
        #expect(LaunchScreen.vaults.tab.settingsPage == .vaults)
        #expect(LaunchScreen.guide.tab.settingsPage == .guide)
        #expect(LaunchScreen.play.tab.settingsPage == .play)
        #expect(LaunchScreen.settings.tab.settingsPage == nil)
        #expect(LaunchScreen.library.tab.place == .library)
    }

    @Test func theMainPlacesAreNamedRecordNotesAndSettings() {
        #expect(RootTab.mainPlaces.map(\.title) == ["Record", "Notes", "Settings"])
        // The ids in the usage log and the launch arguments are unchanged.
        #expect(RootTab.mainPlaces.map(\.rawValue) == ["record", "library", "settings"])
    }

    @Test func theTalkButtonKeepsItsPlaces() {
        #expect(RootTab.allCases.filter { !$0.allowsTalkButton } == [.record, .play, .lab])
    }

    @Test func olderCardsStillNameTheirPlaces() {
        #expect(ReleaseCard.sections(in: "| WHERE    Library, then Home |") == [.library, .record])
        #expect(ReleaseCard.sections(in: "| WHERE    Notes |") == [.library])
        #expect(ReleaseCard.sections(in: "| TRY      send two notes |").isEmpty)
    }
}
