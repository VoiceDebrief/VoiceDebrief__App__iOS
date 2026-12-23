import Foundation
import Testing
@testable import VoiceDebrief

/// Without the audio background mode in the built app, iOS suspends the app when the screen is locked and the
/// recording stops. This reads the app's own Info.plist: the tests run inside the app (TEST_HOST), so
/// `Bundle.main` is the built VoiceDebrief.app. Whether locked recording then works is for a device to show.
@Suite("Background audio")
struct BackgroundAudioTests {
    @Test func theBuiltAppDeclaresTheAudioBackgroundMode() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        #expect(modes?.contains("audio") == true)
    }
}
