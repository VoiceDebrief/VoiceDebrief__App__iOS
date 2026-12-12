import UIKit
import XCTest

/// A picture of every screen of the sgit app, so that the people and agents who write it can see it
/// without a Mac. Run by `.github/workflows/sgit-app-screens.yml` with the scheme `SGitScreens`, on one
/// iPhone and one iPad simulator. Copied in approach from `Apps/VoiceDebrief/UITests/ScreensTests.swift`.
///
/// Each test launches the app with `-SGScreen <id>` and `-SGSampleData <set>` (see
/// `Sources/App/LaunchSample.swift`): an invented vault held in temporary folders, a Keychain in
/// memory, no network. Nothing in these pictures came from a server.
final class ScreensTests: XCTestCase {
    /// sgit-app-screens.yml expects one PNG per entry. Keep it equal to the test methods below.
    static let shots = ["vaults", "vaults-empty", "create", "add", "vault", "vault.folder", "vault.list",
                        "file", "share", "history", "commit", "settings", "gallery",
                        "create-nokey", "vault.local", "vault.adding-adding", "share.key",
                        "vault.adding-refused", "vault-dark", "share.key-dark", "vault-large", "share-large",
                        "secrets", "secret", "questions", "guide",
                        "people-empty", "people-home", "people-you", "people-contacts", "people-inbox", "keys-and-access", "trust-map", "share-with-people", "photo-gallery", "move",
                        "signins", "signins-signedin", "signins-notsetup", "vaults-signins",
                        "lab.dashboard", "lab.homerow", "lab.grid"]

    @MainActor func test01_vaults() { shoot("vaults") }
    @MainActor func test02_vaults_empty() { shoot("vaults", set: "empty") }
    @MainActor func test03_create() { shoot("create") }
    @MainActor func test04_add() { shoot("add") }
    @MainActor func test05_vault() { shoot("vault", wait: 6) }
    @MainActor func test06_vault_folder() { shoot("vault.folder", wait: 6) }
    @MainActor func test07_vault_list() { shoot("vault.list", wait: 6) }
    @MainActor func test08_file() { shoot("file", wait: 6) }
    @MainActor func test09_share() { shoot("share") }
    @MainActor func test10_history() { shoot("history") }
    @MainActor func test11_commit() { shoot("commit", wait: 5) }
    @MainActor func test12_settings() { shoot("settings") }
    @MainActor func test13_gallery() { shoot("gallery", wait: 6) }
    // What round 1 of the review could not see (issue 116).
    @MainActor func test14_create_no_access_key() { shoot("create", set: "nokey") }
    @MainActor func test15_vault_local() { shoot("vault.local", wait: 6) }
    @MainActor func test16_vault_adding() { shoot("vault.adding", set: "adding", wait: 6) }
    @MainActor func test17_share_key() { shoot("share.key") }
    @MainActor func test18_vault_refused() { shoot("vault.adding", set: "refused", wait: 6) }
    // Dark appearance and the third of the accessibility text sizes.
    @MainActor func test19_vault_dark() { shoot("vault", look: "dark", wait: 6) }
    @MainActor func test20_share_key_dark() { shoot("share.key", look: "dark") }
    @MainActor func test21_vault_large() { shoot("vault", look: "large", wait: 6) }
    @MainActor func test22_share_large() { shoot("share", look: "large") }
    // The secrets manager (issues 120, 121).
    @MainActor func test23_secrets() { shoot("secrets", wait: 8) }
    @MainActor func test24_secret() { shoot("secret", wait: 8) }
    @MainActor func test25_questions() { shoot("questions") }
    @MainActor func test26_guide() { shoot("guide") }
    // People, from the shared SGitPeople package (the people session's screens).
    @MainActor func test27_people_empty() { shoot("people-empty") }
    @MainActor func test28_people_home() { shoot("people-home", wait: 6) }
    @MainActor func test29_people_you() { shoot("people-you", wait: 6) }
    @MainActor func test30_people_contacts() { shoot("people-contacts", wait: 6) }
    @MainActor func test31_people_inbox() { shoot("people-inbox", wait: 6) }
    @MainActor func test32_keys_and_access() { shoot("keys-and-access", wait: 6) }
    @MainActor func test33_trust_map() { shoot("trust-map", wait: 6) }
    @MainActor func test34_share_with_people() { shoot("share-with-people", wait: 6) }
    @MainActor func test35_photo_gallery() { shoot("photo-gallery", wait: 8) }
    @MainActor func test36_move() { shoot("move", wait: 6) }
    // Sign-ins (GitHub and AWS), with the debug build's stand-in, and as a release build shows it.
    @MainActor func test37_signins() { shoot("signins", wait: 5) }
    @MainActor func test38_signins_signedin() { shoot("signins", set: "signedin", wait: 5) }
    @MainActor func test39_signins_notsetup() { shoot("signins", set: "notsetup") }
    // The home screen scrolled to its second group, so the Sign-ins row is in a picture.
    @MainActor func test40_vaults_signins() { shoot("vaults", set: "signins", scrollTo: "sg.home.signins") }
    // The large file lab with a simulated send of 23 parts (no network): each must stay responsive while parts move.
    // The owner's send froze on v0.1.166 to v0.1.180; a failure here names the view that freezes.
    @MainActor func test41_lab_dashboard() { keepsMoving("lab.dashboard", until: "Sending a file"); shoot("lab.dashboard", wait: 10) }
    @MainActor func test42_lab_homerow() { shoot("lab.homerow", wait: 10) }
    @MainActor func test43_lab_grid() { shoot("lab.grid", wait: 10) }

    /// Launches the screen and fails unless `text` appears: the simulated send changes the headline after about a
    /// second, which a frozen main thread never shows (the freeze of v0.1.166 to v0.1.181 stopped at "Preparing").
    @MainActor private func keepsMoving(_ screen: String, until text: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-SGScreen", screen, "-SGSampleData", "full", "-AppleLanguages", "(en-GB)", "-AppleLocale", "en_GB"]
        app.launch()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 20), "\(screen) froze: \"\(text)\" never appeared")
        app.terminate()
    }

    func testTheListMatchesTheTestMethods() {
        XCTAssertEqual(Self.shots.count, 43)
        XCTAssertEqual(Set(Self.shots).count, Self.shots.count)
    }

    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    private func shoot(_ screen: String, set: String = "full", look: String? = nil, wait: UInt32 = 4,
                       scrollTo target: String? = nil) {
        // Landscape on iPad: where the folder tree sits beside the files.
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        let app = XCUIApplication()
        app.launchArguments = ["-SGScreen", screen, "-SGSampleData", set,
                               "-AppleLanguages", "(en-GB)", "-AppleLocale", "en_GB"]
        if let look { app.launchArguments += ["-SGLook", look] }
        app.launch()
        // The sample vault is made at launch (key derivation, a dozen files, three commits).
        let marker = app.descendants(matching: .any).matching(identifier: "sg.screen.\(screen)").firstMatch
        let opened = marker.waitForExistence(timeout: 40)
        sleep(wait)
        if let target {
            let element = app.descendants(matching: .any).matching(identifier: target).firstMatch
            var swipes = 0
            while !(element.exists && element.isHittable) && swipes < 8 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(element.exists, "\(target) is not on \(screen)")
            sleep(1)
        }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = (set == "full" ? screen : "\(screen)-\(set)") + (look.map { "-" + $0 } ?? "")
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(opened, "The app did not open \(screen) from its launch arguments")
        app.terminate()
    }
}
