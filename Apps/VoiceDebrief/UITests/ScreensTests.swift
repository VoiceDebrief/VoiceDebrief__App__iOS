import UIKit
import XCTest

/// A picture of every screen, so that the people and agents who write this app can see it without
/// a Mac (issue 016). Run by `.github/workflows/screens.yml` with the scheme `VoiceDebriefScreens`,
/// on one iPhone and one iPad simulator, in light and in dark.
///
/// Each test launches the app with `-VDSampleData <set>` and `-VDScreen <id>` (see
/// `Sources/App/LaunchOptions.swift`): invented notes in a temporary folder, a vault book in
/// memory, no network, no microphone. A simulator has no speech model, no Apple Intelligence and
/// no passkeys, so every state that depends on them is shown from sample data.
///
/// One test per shot, so a crash on one screen cannot stop the others. The attachment's name is
/// the PNG's name: `<screen id>`, `<screen id>-empty` for the empty sample set, or `<screen id>-end`
/// for the same screen scrolled to its end (a long screen needs two pictures).
final class ScreensTests: XCTestCase {
    /// screens.yml expects one PNG per entry. Keep it equal to the test methods below.
    static let shots = [
        "record", "record-empty", "record.recording", "record.working",
        "library", "library-empty",
        "note.finished", "note.transcript", "note.interrupted", "note.working",
        "vaults", "vaults-empty", "vault.detail",
        "settings", "diagnostics", "traffic", "about",
        "note.finished-end", "vaults-end", "vault.detail-end", "diagnostics-end", "about-end",
        "recipients", "words", "settings-end", "lab", "lab.prompt", "credit", "identity",
        "note.queued", "note.finished-send", "note.finished-delete", "record.recording-discard",
        "record.sending", "record-briefing",
        "guide", "guide.feature", "guide.card", "play", "play.game",
        "note.infographic-numbers", "note.infographic-plan",
        "note.infographic-meeting", "note.infographic-ideas",
        "library.talking", "note.email", "note.received", "library.received", "share.sheet",
        "library.projects", "project.page",
        "note.translated", "note.send-in",
        "help", "help.howto", "help.report",
        "week", "week.before", "week.quiet",
        "note.listen", "settings.voice",
        "welcome",
        "note.alone-end",
        "note.no-summary", "note.online-details", "note.infographic-online", "settings.online",
        "library.typing", "ask.answer", "ask.todo", "ask.nothing",
        "welcome-pt", "record-pt", "record.recording-pt", "library-pt",
        "note.finished-pt", "note.no-summary-pt", "ask.answer-pt", "ask.todo-pt",
        "picture.send",
        "note.email-card", "note.email-written",
    ]

    @MainActor func test01_record() { shoot("record") }
    @MainActor func test02_record_empty() { shoot("record", set: "empty") }
    @MainActor func test03_record_recording() { shoot("record.recording") }
    @MainActor func test04_record_working() { shoot("record.working") }
    @MainActor func test05_library() { shoot("library") }
    @MainActor func test06_library_empty() { shoot("library", set: "empty") }
    @MainActor func test07_note_finished() { shoot("note.finished", wait: 6) }
    @MainActor func test08_note_transcript() { shoot("note.transcript") }
    @MainActor func test09_note_interrupted() { shoot("note.interrupted") }
    @MainActor func test10_note_working() { shoot("note.working") }
    @MainActor func test11_vaults() { shoot("vaults", wait: 6) }
    @MainActor func test12_vaults_empty() { shoot("vaults", set: "empty") }
    @MainActor func test13_vault_detail() { shoot("vault.detail", wait: 8) }
    @MainActor func test14_settings() { shoot("settings") }
    @MainActor func test15_diagnostics() { shoot("diagnostics", wait: 5) }
    @MainActor func test16_traffic() { shoot("traffic", wait: 8) }
    @MainActor func test17_about() { shoot("about") }
    @MainActor func test18_note_finished_end() { shoot("note.finished", wait: 6, toTheEnd: true) }
    @MainActor func test19_vaults_end() { shoot("vaults", wait: 6, toTheEnd: true) }
    @MainActor func test20_vault_detail_end() { shoot("vault.detail", wait: 8, toTheEnd: true) }
    @MainActor func test21_diagnostics_end() { shoot("diagnostics", wait: 5, toTheEnd: true) }
    @MainActor func test22_about_end() { shoot("about", toTheEnd: true) }
    @MainActor func test23_recipients() { shoot("recipients") }
    @MainActor func test24_words() { shoot("words") }
    @MainActor func test25_settings_end() { shoot("settings", toTheEnd: true) }
    @MainActor func test26_lab() { shoot("lab") }
    @MainActor func test27_lab_prompt() { shoot("lab.prompt") }
    @MainActor func test28_credit() { shoot("credit", wait: 6) }
    @MainActor func test29_identity() { shoot("identity") }
    @MainActor func test30_note_queued() { shoot("note.queued") }
    // What the app asks before it sends, deletes or discards: tap the control, then the picture.
    // The action row is under the transcript since v0.1.191: off the screen at first, so not yet made by the list.
    @MainActor func test31_send_asks() { shoot("note.finished", wait: 6, toTheEnd: true, tap: "More actions>developer", as: "note.finished-send") }
    @MainActor func test32_delete_asks() { shoot("note.finished", wait: 6, toTheEnd: true, tap: "More actions>Delete from this", as: "note.finished-delete") }
    @MainActor func test34_record_sending() { shoot("record.sending") }
    // Opened again six hours after the last time, on a newer version: what the app says is new.
    @MainActor func test35_record_briefing() {
        let lastOpened = String(Int(Date().timeIntervalSince1970) - 6 * 3600)
        shoot("record", as: "record-briefing", extra: ["-vd.lastOpened", lastOpened, "-vd.lastVersion", "0.1.0"])
    }
    @MainActor func test33_discard_asks() { shoot("record.recording", tap: "Pause>Discard", as: "record.recording-discard") }

    // The Guide (two columns on an iPad: the list, and the latest release card beside it), one feature
    // guide, the release card on its own, and Play as it opens and some way into a game. The record
    // screen's two columns are `record` and `record.recording` on the iPad, which is in landscape.
    @MainActor func test36_guide() { shoot("guide", wait: 5) }
    @MainActor func test37_guide_feature() { shoot("guide.feature", wait: 5) }
    @MainActor func test38_guide_card() { shoot("guide.card", wait: 5) }
    @MainActor func test39_play() { shoot("play", wait: 5) }
    @MainActor func test40_play_game() { shoot("play.game", wait: 5) }
    // One infographic of each kind, from invented notes.
    @MainActor func test41_note_infographic_numbers() { shoot("note.infographic-numbers") }
    @MainActor func test42_note_infographic_plan() { shoot("note.infographic-plan") }
    @MainActor func test43_note_infographic_meeting() { shoot("note.infographic-meeting") }
    @MainActor func test44_note_infographic_ideas() { shoot("note.infographic-ideas") }
    // Talking from the floating button.
    @MainActor func test45_library_talking() { shoot("library.talking", extra: ["-vd.lastOpened", "0", "-vd.talking", "YES"]) }
    // Where else words can go online from, with the line that says so: Make an infographic, and Settings.
    @MainActor func test46_note_infographic_online() { shoot("note.infographic-online") }
    // The Email sheet on a finished note, for an invented person.
    @MainActor func test47_note_email() { shoot("note.email", wait: 5) }
    // A voice note from another app: its page, Notes showing only those, and the share sheet's view.
    @MainActor func test48_note_received() { shoot("note.received", wait: 6) }
    @MainActor func test49_library_received() { shoot("library.received") }
    @MainActor func test50_share_sheet() { shoot("share.sheet", wait: 5) }
    // Invented projects: Notes narrowed to one, and a project's page.
    @MainActor func test51_library_projects() { shoot("library.projects") }
    @MainActor func test52_project_page() { shoot("project.page") }
    // A debrief read in another language, and the Email sheet with a language chosen. Invented translations.
    @MainActor func test53_note_translated() { shoot("note.translated", wait: 5) }
    @MainActor func test54_note_send_in() { shoot("note.send-in", wait: 5) }
    // Help, one how-to, and "Tell us what went wrong" with invented text.
    @MainActor func test55_help() { shoot("help") }
    @MainActor func test56_help_howto() { shoot("help.howto") }
    @MainActor func test57_help_report() { shoot("help.report") }
    // Your week from an invented week, the page before a week is sent, and a week with one note.
    @MainActor func test58_week() { shoot("week", wait: 5) }
    @MainActor func test59_week_before() { shoot("week.before", wait: 5) }
    @MainActor func test60_week_quiet() { shoot("week.quiet", wait: 5) }
    // A note's Listen sheet, with nothing said, and Settings' voice and speed.
    @MainActor func test61_note_listen() { shoot("note.listen", wait: 5) }
    @MainActor func test62_settings_voice() { shoot("settings.voice", wait: 5) }
    // The first launch's one page.
    @MainActor func test63_welcome() { shoot("welcome") }
    // The end of a note with nobody to send to, as a new person has it: "Email this".
    @MainActor func test64_note_alone_end() { shoot("note.alone", wait: 6, toTheEnd: true, advanced: false) }

    // A note with no summary on a device without Apple Intelligence, and Details open over it.
    @MainActor func test65_note_no_summary() { shoot("note.no-summary", wait: 5) }
    @MainActor func test66_note_online_details() { shoot("note.online-details", wait: 5) }
    @MainActor func test67_settings_online() { shoot("settings.online") }

    // The box at the bottom of Notes with words typed, and its answers: lines, still to do, nothing found.
    @MainActor func test68_library_typing() { shoot("library.typing") }
    @MainActor func test69_ask_answer() { shoot("ask.answer", wait: 5) }
    @MainActor func test70_ask_todo() { shoot("ask.todo", wait: 5) }
    @MainActor func test71_ask_nothing() { shoot("ask.nothing", wait: 5) }

    // The screens with Portuguese wording, on a device set to Portuguese. The invented notes stay in English.
    @MainActor func test72_welcome_pt() { shoot("welcome", wait: 5, as: "welcome-pt", portuguese: true) }
    @MainActor func test73_record_pt() { shoot("record", wait: 5, as: "record-pt", portuguese: true) }
    @MainActor func test74_record_recording_pt() { shoot("record.recording", wait: 5, as: "record.recording-pt", portuguese: true) }
    @MainActor func test75_library_pt() { shoot("library", wait: 5, as: "library-pt", portuguese: true) }
    @MainActor func test76_note_finished_pt() { shoot("note.finished", wait: 5, as: "note.finished-pt", portuguese: true) }
    @MainActor func test77_note_no_summary_pt() { shoot("note.no-summary", wait: 5, as: "note.no-summary-pt", portuguese: true) }
    @MainActor func test78_ask_answer_pt() { shoot("ask.answer", wait: 5, as: "ask.answer-pt", portuguese: true) }
    @MainActor func test79_ask_todo_pt() { shoot("ask.todo", wait: 5, as: "ask.todo-pt", portuguese: true) }
    // Sending an invented picture, with nobody chosen on Record: nobody is chosen here either.
    @MainActor func test80_picture_send() { shoot("picture.send", wait: 5) }
    // A note that asks for an email: its card, and the email open to be read. Typed by hand, written by no model.
    @MainActor func test81_note_email_card() { shoot("note.email-card", wait: 5) }
    @MainActor func test82_note_email_written() { shoot("note.email-written", wait: 5) }

    /// Each page has its title in the system's bar, and nothing of ours sits above it: the green Home bar, which
    /// once covered titles on an iPad (18 December 2026), is gone. Measured, not pictured.
    @MainActor func testEachPageHasItsTitleAndNoHomeBar() {
        let pages = [("record", "Record"), ("library", "Notes"), ("settings", "Settings"), ("vaults", "Vaults"),
                     ("about", "About")]
        for (screen, title) in pages {
            if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
            let app = XCUIApplication()
            app.launchArguments = ["-VDSampleData", "full", "-VDScreen", screen, "-vd.localeId", "en-GB",
                                   "-AppleLanguages", "(en-GB)", "-AppleLocale", "en_GB", "-vd.lastOpened", "0",
                                   "-vd.advanced", "YES"]
            app.launch()
            let heading = app.navigationBars.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(heading.waitForExistence(timeout: 10), "\(screen): no title \(title) in a navigation bar")
            XCTAssertFalse(app.buttons["Back to Home"].exists, "\(screen): there is still a Home bar")
            app.terminate()
        }
    }

    func testTheListMatchesTheTestMethods() {
        XCTAssertEqual(Self.shots.count, 80)
        XCTAssertEqual(Set(Self.shots).count, Self.shots.count)
    }

    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    private func shoot(_ screen: String, set: String = "full", wait: UInt32 = 3, toTheEnd: Bool = false,
                       tap: String? = nil, as name: String? = nil, extra: [String]? = nil, advanced: Bool = true, portuguese: Bool = false) {
        // Landscape on iPad: the size at which the layout has most room to go wrong. screens.yml
        // turns the PNG upright from its EXIF orientation (the capture is the portrait framebuffer).
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        let app = XCUIApplication()
        // -vd.localeId is the app's own setting, given for this launch only: a simulator's speech
        // model reports no languages, and without one the record screen shows only that warning.
        // British dates and numbers, whatever the runner's simulator was set up with.
        // Every part shown, whatever the simulator has stored (issue 061).
        app.launchArguments = ["-VDSampleData", set, "-VDScreen", screen, "-vd.localeId", portuguese ? "pt-PT" : "en-GB",
                               "-AppleLanguages", portuguese ? "(pt-PT)" : "(en-GB)",
                               "-AppleLocale", portuguese ? "pt_PT" : "en_GB",
                               "-vd.advanced", advanced ? "YES" : "NO"]
        // Every picture is a first opening unless it says otherwise: without this, the second launch
        // on a simulator would show what is new since the first.
        app.launchArguments += extra ?? ["-vd.lastOpened", "0"]
        app.launch()
        sleep(wait)
        if toTheEnd {
            // Four fast swipes reach the end of every screen there is today; a fifth would do no harm.
            for _ in 0..<4 { app.swipeUp(velocity: .fast) }
            sleep(1)
        }
        var tapped = true
        if let tap {
            // By a word in the label, whatever its case, so that a reworded button is still found: the
            // button for the developer has been renamed twice.
            // "A>B" taps A, then B: Discard only shows once paused, and the rarer actions sit in a menu.
            for word in tap.split(separator: ">") {
                let control = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", String(word))).firstMatch
                tapped = control.waitForExistence(timeout: 5)
                guard tapped else { break }
                control.tap()
                sleep(2)
            }
        }
        // The picture first: a slow accessibility query must not cost the screenshot. The whole
        // screen, not the app element, whose capture is cropped wrongly in landscape on iPad.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name ?? (toTheEnd ? "\(screen)-end" : (set == "full" ? screen : "\(screen)-\(set)"))
        attachment.lifetime = .keepAlways
        add(attachment)
        let marker = app.descendants(matching: .any).matching(identifier: "vd.screen.\(screen)").firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "The app did not open \(screen) from its launch arguments")
        XCTAssertTrue(tapped, "There is no button whose name contains \(tap ?? "") on \(screen): the picture is of the screen without it")
        app.terminate()
    }
}
