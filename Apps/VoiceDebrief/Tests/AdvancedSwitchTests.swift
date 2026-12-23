import Foundation
import Testing
@testable import VoiceDebrief

/// Issue 061: the "Show advanced features" switch.
@Suite("Advanced switch")
@MainActor
struct AdvancedSwitchTests {
    /// Keys of its own, so that nothing the test host stored is read.
    @MainActor private struct Install {
        let defaults = UserDefaults.standard
        let key = "test.advanced.\(UUID().uuidString)"
        let welcomedKey = "test.welcomed.\(UUID().uuidString)"
        let notes = NoteStoreTests.temporaryRoot().appending(path: "notes", directoryHint: .isDirectory)

        func decide() -> Bool? {
            Features.decideDefault(in: defaults, notes: notes, key: key, welcomedKey: welcomedKey)
            return defaults.object(forKey: key) as? Bool
        }

        func clean() {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: welcomedKey)
            try? FileManager.default.removeItem(at: notes)
        }
    }

    private func addNote(to install: Install) throws {
        try FileManager.default.createDirectory(at: install.notes.appending(path: "invented", directoryHint: .isDirectory),
                                                withIntermediateDirectories: true)
    }

    @Test func aNewInstallStartsOffAndIsDecidedOnce() throws {
        let install = Install()
        defer { install.clean() }
        #expect(install.decide() == false)
        install.defaults.set(true, forKey: install.welcomedKey)
        try addNote(to: install)
        #expect(install.decide() == false)
    }

    @Test func anInstallThatDismissedTheWelcomeStartsOn() {
        let install = Install()
        defer { install.clean() }
        install.defaults.set(true, forKey: install.welcomedKey)
        #expect(install.decide() == true)
    }

    @Test func anInstallWithNotesStartsOn() throws {
        let install = Install()
        defer { install.clean() }
        try addNote(to: install)
        #expect(install.decide() == true)
    }

    @Test func aLibraryThatCannotBeListedCountsAsInUse() throws {
        let install = Install()
        defer { install.clean() }
        // A file where the folder should be: it is there and cannot be listed.
        try FileManager.default.createDirectory(at: install.notes.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: install.notes)
        #expect(install.decide() == true)
    }

    @Test func everyPartShowsWhenOnAndNoneWhenOffAndUnused() {
        for part in AppPart.allCases {
            #expect(Features(advanced: true).shows(part))
            #expect(!Features(advanced: false).shows(part))
        }
        let off = Features(advanced: false)
        #expect(Set(RootTab.allCases.filter { !off.showsTab($0) }) == [.inbox, .agents, .play, .credit, .activity, .lab, .about])
        #expect(RootTab.allCases.allSatisfy { Features(advanced: true).showsTab($0) })
        #expect(MoreHubView.shownGroups(off).flatMap(\.tabs) == [.guide, .identity, .words, .settings])
    }

    @Test func aPartInUseStaysAndNothingElseComesWithIt() {
        for used in [Features(advanced: false, agentsVaultChosen: true), Features(advanced: false, noteToClaude: true)] {
            #expect(AppPart.allCases.filter { used.shows($0) } == [.agents])
            #expect(used.showsTab(.inbox) && used.showsTab(.agents))
        }
        #expect(AppPart.allCases.filter { Features(advanced: false, localModel: true).shows($0) } == [.diagnostics])
    }

    @Test func aNoteSentOrWaitingToGoToClaudeCounts() {
        var note = Note(id: "invented", createdAt: Date(), run: DebriefRun(source: "Recorded here", localeId: "en-GB"),
                        audioName: nil, processing: false)
        #expect(!Features.wentToClaude([note]))
        note.pendingSend = Recipient(name: RecipientStore.builtInName, link: DeveloperLane.builtInLink)
        #expect(Features.wentToClaude([note]))
    }

    @Test func aChosenClaudeIsClearedWhenHiddenButNotDuringARecording() {
        let claude = DeveloperLane.builtInLink
        #expect(AddresseeChoice.clearsWhenHidden(chosen: claude, claudeShown: false, recording: false))
        #expect(!AddresseeChoice.clearsWhenHidden(chosen: claude, claudeShown: false, recording: true))
        #expect(!AddresseeChoice.clearsWhenHidden(chosen: claude, claudeShown: true, recording: false))
        #expect(!AddresseeChoice.clearsWhenHidden(chosen: "someone else", claudeShown: false, recording: false))
    }

    @Test func aPictureNeverFallsBackToClaudeWhenHidden() throws {
        let file = NoteStoreTests.temporaryRoot().appending(path: "recipients.json")
        let recipients = RecipientStore(file: file)
        let off = Features(advanced: false)
        #expect(recipients.offered(off).first == nil)
        // An invented lane that borrows the public key built into the test build.
        let key = try #require(DeveloperLane.builtInLink.split(separator: ".").last)
        #expect(recipients.add(name: "Maria (invented)", text: "sgi1.mariainvented." + String(repeating: "0", count: 16) + "." + key))
        #expect(recipients.offered(off).first?.name == "Maria (invented)")
        #expect(recipients.offered(Features(advanced: true)).first == recipients.builtIn)
    }

    @Test func helpDoesNotSpeakOfHiddenPartsAsIfTheyWereThere() throws {
        let off = Features(advanced: false)
        for item in HelpBook.all { #expect((item.part == nil) == (item.plain == nil), "\(item.id)") }
        for id in ["call", "sendto", "cost", "debrief"] {
            let item = try #require(HelpBook.all.first { $0.id == id })
            let said = item.text(off)
            #expect(!said.contains("Claude") && !said.contains("Credit") && !said.contains("local model"), "\(id)")
            #expect(item.text(Features(advanced: true)) == item.answer)
        }
    }
}
