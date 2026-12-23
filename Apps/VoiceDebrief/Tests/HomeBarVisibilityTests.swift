import Foundation
import Testing
@testable import VoiceDebrief

@Suite("The Home bar over a note page")
@MainActor
struct HomeBarVisibilityTests {
    @Test func aNoteOpenInOneTabHidesOnlyThatTabsBar() {
        let visibility = HomeBarVisibility()
        let library = UUID(), inbox = UUID()
        visibility.hide(for: "a", in: library)
        #expect(visibility.hidden(in: library))
        #expect(!visibility.hidden(in: inbox))
        // Coming back to the tab: the page appears again, and nothing that follows the change of tab undoes it.
        visibility.hide(for: "a", in: library)
        #expect(visibility.hidden(in: library))
        visibility.show(for: "a", in: library)
        #expect(!visibility.hidden(in: library))
    }

    @Test func theBarStaysAwayWhileAnotherNoteIsStillOpen() {
        let visibility = HomeBarVisibility()
        let library = UUID()
        visibility.hide(for: "a", in: library)
        visibility.hide(for: "b", in: library)
        visibility.show(for: "a", in: library)
        #expect(visibility.hidden(in: library))
    }
}
