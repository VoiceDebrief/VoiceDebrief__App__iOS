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
        let root = NoteStoreTests.temporaryRoot()
        var notes: URL { root.appending(path: "notes", directoryHint: .isDirectory) }
        var contacts: URL { root.appending(path: "recipients.json") }
        var vaults: URL { root.appending(path: "vaults", directoryHint: .isDirectory) }

        func decide() -> Bool? {
            Features.decideDefault(in: defaults, notes: notes, contacts: contacts, vaults: vaults,
                                   key: key, welcomedKey: welcomedKey)
            return defaults.object(forKey: key) as? Bool
        }

        func clean() {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: welcomedKey)
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// An invented lane that borrows the public key built into the test build.
    private func inventedLink() throws -> String {
        let key = try #require(DeveloperLane.builtInLink.split(separator: ".").last)
        let token = String(repeating: "0", count: 16)
        let link = "sgi1.mariainvented.\(token).\(key)"
        return link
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

    @Test func anInstallWithASavedContactStartsOn() throws {
        let install = Install()
        defer { install.clean() }
        let store = RecipientStore(file: install.contacts)
        let link = try inventedLink()
        #expect(store.add(name: "Maria (invented)", text: link))
        #expect(install.decide() == true)
    }

    @Test func anEmptyContactsFileDoesNotCountAndAVaultFolderDoes() throws {
        let empty = Install()
        defer { empty.clean() }
        try FileManager.default.createDirectory(at: empty.root, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: empty.contacts)
        #expect(empty.decide() == false)

        let withVault = Install()
        defer { withVault.clean() }
        try FileManager.default.createDirectory(at: withVault.vaults.appending(path: "invented", directoryHint: .isDirectory),
                                                withIntermediateDirectories: true)
        #expect(withVault.decide() == true)
    }

    @Test func aLibraryThatCannotBeListedCountsAsInUse() throws {
        let install = Install()
        defer { install.clean() }
        // A file where the folder should be: it is there and cannot be listed.
        try FileManager.default.createDirectory(at: install.root, withIntermediateDirectories: true)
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
        #expect(SettingsLayout.all(off) == [.help, .contacts, .vaults, .identity, .words, .guide, .activity])
        #expect(SettingsLayout.advanced(off).isEmpty)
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
        for name in [RecipientStore.builtInName, "Claude", "Claude (your lane)"] {
            note.pendingSend = Recipient(name: name, link: DeveloperLane.builtInLink)
            #expect(Features.wentToClaude([note]))
        }
        // Somebody else whose name begins the same way.
        note.pendingSend = Recipient(name: "Claudette (invented)", link: DeveloperLane.builtInLink)
        #expect(!Features.wentToClaude([note]))
    }

    @Test func aChosenClaudeIsClearedWhenHiddenButNotDuringARecording() {
        let claude = DeveloperLane.builtInLink
        #expect(AddresseeChoice.clearsWhenHidden(chosen: claude, claudeShown: false, recording: false))
        #expect(!AddresseeChoice.clearsWhenHidden(chosen: claude, claudeShown: false, recording: true))
        #expect(!AddresseeChoice.clearsWhenHidden(chosen: claude, claudeShown: true, recording: false))
        #expect(!AddresseeChoice.clearsWhenHidden(chosen: "someone else", claudeShown: false, recording: false))
    }

    @Test func aPictureIsAddressedToNobodyUnlessChosen() throws {
        let file = NoteStoreTests.temporaryRoot().appending(path: "recipients.json")
        let recipients = RecipientStore(file: file)
        let off = Features(advanced: false)
        let on = Features(advanced: true)
        #expect(recipients.pictureRecipient(chosen: nil, off) == nil)
        let link = try inventedLink()
        #expect(recipients.add(name: "Maria (invented)", text: link))
        let maria = try #require(recipients.added.first)
        // One contact, and still nobody is picked for the person.
        #expect(recipients.pictureRecipient(chosen: nil, off) == nil)
        #expect(recipients.pictureRecipient(chosen: maria, off) == maria)
        #expect(recipients.pictureRecipient(chosen: recipients.builtIn, off) == nil)
        #expect(recipients.offered(off) == [maria])
        // On: nobody either, though Claude (developer) is offered; a choice made on Record is kept.
        #expect(recipients.pictureRecipient(chosen: nil, on) == nil)
        #expect(recipients.offered(on) == recipients.all)
        #expect(recipients.pictureRecipient(chosen: recipients.builtIn, on) == recipients.builtIn)
        #expect(recipients.pictureRecipient(chosen: maria, on) == maria)
    }

    @Test func helpDoesNotSpeakOfHiddenPartsAsIfTheyWereThere() throws {
        let off = Features(advanced: false)
        let changed = ["call", "debrief", "sendto", "claude", "reply", "ipad", "model", "lab", "diagnostics", "cost"]
        #expect(HelpBook.all.filter { $0.part != nil }.map(\.id) == changed)
        for item in HelpBook.all { #expect((item.part == nil) == (item.plain == nil), "\(item.id)") }
        // Words each shorter answer must not have, and, for those about a hidden part itself, what it must say.
        let never = ["call": "Claude", "debrief": "local model", "sendto": "Claude", "diagnostics": "then Diagnostics", "cost": "Credit"]
        let says = ["claude", "reply", "ipad", "model", "lab"]
        for id in changed {
            let item = try #require(HelpBook.all.first { $0.id == id })
            let said = item.text(off)
            #expect(said == item.plain && said != item.answer, "\(id)")
            #expect(item.text(Features(advanced: true)) == item.answer, "\(id)")
            if let word = never[id] { #expect(!said.contains(word), "\(id)") }
            if says.contains(id) { #expect(said.contains("advanced features"), "\(id)") }
        }
    }
}
