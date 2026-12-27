import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Voice notes from other apps")
@MainActor
struct ReceivedNoteTests {
    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "received-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static let shared = Date(timeIntervalSince1970: 1_794_900_000)

    static func note(_ received: ReceivedNote?, transcriptOnly: Bool? = nil) -> Note {
        var note = Note(id: "a", createdAt: shared.addingTimeInterval(500),
                        run: DebriefRun(source: "Shared: invented.opus (Ogg Opus)", localeId: "en-GB"),
                        audioName: nil, processing: false)
        note.received = received
        note.transcriptOnly = transcriptOnly
        return note
    }

    @Test func itGoesOnlineByItselfOnlyIfTheSheetSaidSoAndTheYesCameFirst() {
        let told = Self.note(ReceivedNote(sharedAt: Self.shared, onlineByItself: true))
        let before = Self.shared.addingTimeInterval(-60)
        let after = Self.shared.addingTimeInterval(60)
        #expect(OnlineRule.refusal(told, askedAt: nil, consentSince: before) == nil)
        // A yes given after it was shared, though before the note was made: an older note.
        #expect(OnlineRule.refusal(told, askedAt: nil, consentSince: after) != nil)
        let untold = Self.note(ReceivedNote(sharedAt: Self.shared, onlineByItself: false))
        #expect(OnlineRule.refusal(untold, askedAt: nil, consentSince: before) != nil)
        // Pressing the button on the note still writes it.
        #expect(OnlineRule.refusal(untold, askedAt: after.addingTimeInterval(1000), consentSince: after) == nil)
        let kept = Self.note(ReceivedNote(sharedAt: Self.shared, onlineByItself: true), transcriptOnly: true)
        #expect(OnlineRule.refusal(kept, askedAt: nil, consentSince: before) != nil)
    }

    @Test func beingFromSomebodyIsNotBeingForAPerson() {
        let note = Self.note(ReceivedNote(sharedAt: Self.shared, from: "Maria (invented)", onlineByItself: true))
        #expect(note.fromName == "Maria (invented)")
        #expect(!note.keepsReceivedWordsOnly)
        #expect(Self.note(ReceivedNote(sharedAt: Self.shared, onlineByItself: true), transcriptOnly: true).keepsReceivedWordsOnly)
        #expect(!note.isForAPerson)
        #expect(note.personName == nil)
    }

    @Test func theSheetsWordsFollowWhatTheAppWroteDown() {
        #expect(ShareTold(nil) == .unknown)
        #expect(ShareTold(.cannot) == .cannot)
        #expect(ShareTold(.onDevice).mayGoOnline == false)
        #expect(ShareTold(.cannot).mayGoOnline == false)
        #expect(ShareTold(.online).mayGoOnline)
        #expect(ShareTold(nil).mayGoOnline)
        #expect(ShareTold.online.words(receivers: "the invented service").contains("goes online to be debriefed, to the invented service"))
        #expect(ShareRecordKeeper.debriefs(for: .localModel) == .onDevice)
        #expect(ShareRecordKeeper.debriefs(for: .online) == .online)
        #expect(ShareRecordKeeper.debriefs(for: .switchedOff) == .cannot)
    }

    @Test func transcriptOnlyIsOfferedOnlyWhereItCouldGoOnline() {
        let form = ShareForm()
        form.apply(ShareAppRecord(debriefs: .onDevice))
        form.transcriptOnly = true
        #expect(form.details(order: 0).transcriptOnly == false)
        var online = ShareAppRecord(debriefs: .online)
        online.agreed = ShareAppRecord.onlineWords
        form.apply(online)
        #expect(form.details(order: 0).transcriptOnly)
        #expect(form.details(order: 0).told == .online)
    }

    @Test func namesAndLanguagesAreRememberedAndCanBeRemoved() {
        let shelf = ShareShelf(root: Self.folder())
        #expect(shelf.read() == nil)
        shelf.change { $0.remember(sender: "  Maria  ", localeId: "pt-PT") }
        shelf.change { $0.remember(sender: "João", localeId: "en-GB") }
        shelf.change { $0.remember(sender: "maria", localeId: nil) }
        #expect(shelf.read()?.senders == [ShareSender(name: "maria", localeId: "pt-PT"), ShareSender(name: "João", localeId: "en-GB")])
        shelf.change { $0.forget(sender: "Maria") }
        #expect(shelf.read()?.senders.map(\.name) == ["João"])
        for index in 0 ..< 20 { shelf.change { $0.remember(sender: "Invented \(index)", localeId: nil) } }
        #expect(shelf.read()?.senders.count == ShareAppRecord.mostSenders)

        let form = ShareForm()
        form.apply(ShareAppRecord(languages: ["en-GB", "pt-PT"], senders: [ShareSender(name: "Maria", localeId: "pt-PT")]))
        form.from = "maria"
        form.nameChanged()
        #expect(form.localeId == "pt-PT")
    }

    @Test func severalSharedTogetherKeepTheirOrderAndDetails() throws {
        let inbox = ShareInboxTests.inbox()
        let shelf = ShareShelf(root: Self.folder())
        for (order, name) in ["first.opus", "second.opus", "third.opus"].enumerated() {
            try inbox.keep(fileAt: try ShareInboxTests.sourceFile(), originalName: name, typeIdentifier: "org.xiph.opus",
                           seconds: nil, now: Self.shared,
                           details: ShareDetails(from: "Maria (invented)", localeId: "pt-PT", transcriptOnly: true,
                                                 told: .online, order: order))
        }
        #expect(inbox.waiting().map(\.parcel.originalName) == ["first.opus", "second.opus", "third.opus"])
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let session = DebriefSession(store: store)
        let made = session.takeShared(from: inbox, localeId: "en-GB", shelf: shelf)
        let notes = made.compactMap { store.note($0) }
        #expect(notes.map(\.run.source) == ["first", "second", "third"].map { "Shared: \($0).opus (Ogg Opus)" })
        #expect(notes.map(\.createdAt) == notes.map(\.createdAt).sorted())
        #expect(notes.allSatisfy { $0.run.localeId == "pt-PT" && $0.transcriptOnly == true })
        #expect(notes.allSatisfy { $0.received == ReceivedNote(sharedAt: Self.shared, from: "Maria (invented)", onlineByItself: true) })
        #expect(shelf.read()?.sender(named: "Maria (invented)")?.localeId == "pt-PT")
        #expect(inbox.waiting().isEmpty)
    }

    @Test func onesOwnVoiceIsAnOrdinaryNoteThatGoesAsOnesOwnDo() throws {
        let form = ShareForm()
        #expect(!form.mine)
        form.apply(ShareAppRecord(debriefs: .onDevice))
        form.from = "Maria (invented)"
        form.mine = true
        let details = form.details(order: 0)
        #expect(details.mine && details.from == nil)
        #expect(!ShareTold.online.words(receivers: nil, mine: true).contains("somebody else"))
        #expect(!ShareForm().mine)

        let inbox = ShareInboxTests.inbox()
        try inbox.keep(fileAt: try ShareInboxTests.sourceFile(), originalName: "memo.opus", typeIdentifier: "org.xiph.opus",
                       seconds: nil, now: Self.shared, details: details)
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let session = DebriefSession(store: store)
        let id = try #require(session.takeShared(from: inbox, localeId: "en-GB").first)
        let note = try #require(store.note(id))
        #expect(note.cameFromShare && !note.isReceived && note.fromName == nil)
        // The sheet said "on this device": it waits for the person's press, own voice or not.
        let before = Self.shared.addingTimeInterval(-60)
        #expect(OnlineRule.refusal(note, askedAt: nil, consentSince: before) != nil)
        #expect(OnlineRule.refusal(note, askedAt: Date(), consentSince: before) == nil)
        // Where the sheet said online it goes, if the yes came before it was shared.
        let told = Self.note(ReceivedNote(sharedAt: Self.shared, onlineByItself: true, mine: true))
        #expect(OnlineRule.refusal(told, askedAt: nil, consentSince: before) == nil)
        #expect(OnlineRule.refusal(told, askedAt: nil, consentSince: Self.shared.addingTimeInterval(60)) != nil)
        // Changed on the note: somebody else's again, and what the sheet said still counts.
        store.setMine(id, false)
        let other = try #require(store.note(id))
        #expect(other.isReceived)
        #expect(OnlineRule.refusal(other, askedAt: nil, consentSince: Self.shared.addingTimeInterval(-60)) != nil)
    }

    @Test func aDebriefMadeTheOtherWayIsSaidToBe() {
        var note = Self.note(ReceivedNote(sharedAt: Self.shared, onlineByItself: true))
        note.run.debrief = "## Key points\n- a\n## Actions\n- b\n## In one sentence\nC."
        #expect(note.debriefMadeTheOtherWay != nil)
        note.received?.mine = true
        #expect(note.debriefMadeTheOtherWay == nil)
        note.run.debrief = "## What they say\n- a\n## In one sentence\nC."
        #expect(note.debriefMadeTheOtherWay != nil)
        note.received?.mine = nil
        #expect(note.debriefMadeTheOtherWay == nil)
    }

    @Test func aParcelFromBeforeStillReadsAndDoesNotGoOnlineByItself() throws {
        let old = #"{"format":"voicedebrief.ai/share-parcel/v1","id":"x","fileName":"a.opus","originalName":"a.opus","typeIdentifier":"org.xiph.opus","bytes":1,"receivedAt":"2026-11-17T09:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let parcel = try decoder.decode(ShareParcel.self, from: Data(old.utf8))
        #expect(parcel.told == nil && parcel.from == nil && parcel.order == nil)
        let inbox = ShareInboxTests.inbox()
        try inbox.keep(fileAt: try ShareInboxTests.sourceFile(), originalName: "a.opus", typeIdentifier: "org.xiph.opus", seconds: nil)
        let store = NoteStore(root: NoteStoreTests.temporaryRoot())
        let session = DebriefSession(store: store)
        let id = try #require(session.takeShared(from: inbox, localeId: "en-GB").first)
        #expect(store.note(id)?.received?.onlineByItself == false)
    }

    @Test func aDateInTheFileNameIsReadOnlyFromWhatsAppsNames() {
        let day = Received.dateInFileName(of: "Shared: PTT-20261117-WA0003.opus (Ogg Opus)")
        #expect(day != nil)
        #expect(Received.dateInFileName(of: "Shared: WhatsApp Audio 2026-11-17 at 14.32.05.opus") == day)
        #expect(Received.dateInFileName(of: "Shared: PTT-20261340-WA0003.opus") == nil)
        #expect(Received.dateInFileName(of: "Shared: 20261117 meeting.m4a") == nil)
        #expect(Received.dateInFileName(of: "PTT-20261117-WA0003.opus") == nil)
    }

    @Test func theQuickLengthAgreesWithTheWholeFile() throws {
        for name in ["oggfixture-tone-440-short.opus"] {
            let url = try OggFixtureFiles.url(name)
            let whole = try OggOpus.parse(try Data(contentsOf: url)).seconds
            let quick = try #require(OggDuration.seconds(of: url))
            #expect(abs(quick - whole) < 0.001)
        }
    }
}
