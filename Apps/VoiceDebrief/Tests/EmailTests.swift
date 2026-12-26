import Foundation
import Testing
@testable import VoiceDebrief

/// Email on a note: what is offered, what the message says, the address check, the kept addresses and the
/// words afterwards. Every note, name and address here is invented.
private func note(debrief: String? = "## Key points\n- The roof leaks.", processing: Bool = false) -> Note {
    var run = DebriefRun(source: "Invented", localeId: "en-GB")
    run.transcript = Transcript(localeId: "en-GB", lines: [TranscriptLine(startMs: 0, endMs: 1000, text: "The roof leaks.")])
    run.debrief = debrief
    return Note(id: "invented", createdAt: Date(), run: run, processing: processing)
}

private func contact(_ name: String, _ link: String) -> Recipient { Recipient(name: name, link: link) }

struct EmailOfferTests {
    @Test func onlyADebriefOrAnInfographicOffersEmail() {
        #expect(EmailRules.hasSomething(note()))
        #expect(!EmailRules.hasSomething(note(debrief: nil)))
        #expect(!EmailRules.hasSomething(note(debrief: "  \n")))
        var drawn = note(debrief: nil)
        var info = Infographic()
        info.decisions = [InfoPoint(text: "One"), InfoPoint(text: "Two")]
        drawn.infographic = info
        #expect(EmailRules.hasSomething(drawn))
    }

    @Test func theRecordingAndTranscriptStartOffAndOnlyWhatExistsGoes() {
        let start = EmailChoice()
        #expect(!start.recording && !start.transcript)
        let available = EmailAvailable.of(note(), hasRecording: false)
        #expect(available == EmailAvailable(debrief: true, infographic: false, recording: false, transcript: true))
        var all = EmailChoice(debrief: true, infographic: true, recording: true, transcript: true).limited(to: available)
        #expect(all == EmailChoice(debrief: true, infographic: false, recording: false, transcript: true))
        all.debrief = false
        all.transcript = false
        #expect(all.isEmpty)
    }

    @Test func noDraftWhileRecordingOrWritingUp() {
        #expect(EmailRules.waitReason(note(), recordingRunning: false, writing: false) == nil)
        #expect(EmailRules.waitReason(note(), recordingRunning: true, writing: false)?.contains("recording") == true)
        #expect(EmailRules.waitReason(note(), recordingRunning: false, writing: true) != nil)
        #expect(EmailRules.waitReason(note(processing: true), recordingRunning: false, writing: false) != nil)
    }
}

struct EmailTextTests {
    @Test func theHTMLHasHeadingsAndBulletsAndEscapesEverything() {
        let html = EmailText.html(debrief: "## Key <points>\n- A & B\n- \"quoted\" 'too'\n<script>x</script>",
                                  transcript: "One <b>.\n\nTwo.")
        #expect(html.contains("<h3>Key &lt;points&gt;</h3>"))
        #expect(html.contains("<ul>\n<li>A &amp; B</li>\n<li>&quot;quoted&quot; &#39;too&#39;</li>\n</ul>"))
        #expect(html.contains("<p>&lt;script&gt;x&lt;/script&gt;</p>"))
        #expect(!html.contains("<script>"))
        #expect(html.contains("<h3>Transcript</h3>\n<p>One &lt;b&gt;.</p>\n<p>Two.</p>"))
        #expect(html.contains(EmailText.madeWith))
    }

    @Test func nothingSwitchedOffIsInTheMessage() {
        let html = EmailText.html(debrief: nil, transcript: nil)
        #expect(!html.contains("<h3>"))
        #expect(html.contains(EmailText.madeWith))
        #expect(EmailText.plain(title: "Roof", debrief: "## Actions\n- **Ring** the roofer", transcript: nil)
            == "Roof\n\nActions\n- Ring the roofer\n\nMade with VoiceDebrief")
    }

    @Test func theSubjectIsTheTitleOnOneLine() {
        var titled = note()
        titled.customTitle = "Shed roof"
        #expect(EmailRules.subject(titled) == "Shed roof")
    }

    @Test func attachmentsHaveSensibleNamesAndTypes() {
        let url = URL(fileURLWithPath: "/tmp/x/audio.M4A")
        #expect(EmailAttachment.recordingName(for: url) == "Voice note.m4a")
        #expect(EmailAttachment.knownType(ending: url.pathExtension) == "audio/mp4")
        #expect(EmailAttachment.knownType(ending: "wav") == "audio/wav")
        #expect(EmailAttachment.knownType(ending: "xyz") == nil)
    }

    @Test func largeAttachmentsAreWarnedAbout() {
        #expect(EmailSize.of(bytes: 3_000_000) == .fine)
        #expect(EmailSize.of(bytes: 3_000_001) == .large)
        #expect(EmailSize.of(bytes: 15_000_001) == .tooLargeForMany)
        #expect(EmailSize.fine.warning == nil)
        #expect(EmailSize.large.warning?.contains("large") == true)
        #expect(EmailSize.tooLargeForMany.warning?.contains("20 to 25 MB") == true)
    }

    @Test func theWordsAfterwardsNeverSayDelivered() {
        let all: [EmailOutcome] = [.sent, .saved, .cancelled, .failed, .shared, .shareClosed, .shareFailed]
        #expect(all.allSatisfy { !$0.words.lowercased().contains("delivered") })
        #expect(EmailOutcome.sent.words.hasPrefix("Handed to Mail"))
        #expect(EmailOutcome.shared.words.contains("does not know"))
        #expect(all.filter(\.handedOn) == [.sent, .saved, .shared])
    }

    @Test func theAddressCheck() {
        for good in ["maria@example.com", "  a.b+c@sub.example.org ", "joão@exemplo.pt"] {
            #expect(EmailAddressCheck.isSound(good), "\(good)")
        }
        for bad in ["", "maria", "maria@", "@example.com", "maria@example", "a@@example.com", "a b@example.com",
                    "a..b@example.com", ".a@example.com", "a@example..com", "a@-example.com", "a@example.c",
                    "Maria <a@example.com>", "a@example.com,b@example.com"] {
            #expect(!EmailAddressCheck.isSound(bad), "\(bad)")
        }
    }
}

@MainActor
struct EmailBookTests {
    private func temporary(_ name: String = "email-addresses.json") -> URL {
        FileManager.default.temporaryDirectory.appending(path: "vd-email-test-\(UUID().uuidString)").appending(path: name)
    }

    @Test func keptAddressesAreReadBackAndCanBeRemoved() {
        let file = temporary()
        let book = EmailBook(file: file)
        #expect(book.entries.isEmpty)
        book.keep(EmailPerson(name: "Ana", address: " ana@example.com "))
        book.keep(EmailPerson(name: "Ana B", address: "ANA@example.com"))
        book.keep(EmailPerson(name: "Maria", address: "maria@example.com"), contact: "link-maria")
        book.keep(EmailPerson(name: "Maria", address: "m2@example.com"), contact: "link-maria")
        let again = EmailBook(file: file)
        #expect(again.entries.map(\.address) == ["ANA@example.com", "m2@example.com"])
        #expect(again.address(forContact: "link-maria") == "m2@example.com")
        again.remove(again.entries[0])
        #expect(EmailBook(file: file).entries.map(\.contact) == ["link-maria"])
    }

    @Test func aRenamedContactKeepsItsAddressAndARemovedOneLosesIt() {
        let entries = [EmailEntry(name: "Old name", address: "a@example.com", contact: "one"),
                       EmailEntry(name: "Ben", address: "ben@example.com")]
        let renamed = KeptAddresses.offered(entries, contacts: [contact("New name", "one")])
        #expect(renamed.map(\.name) == ["New name", "Ben"])
        #expect(KeptAddresses.offered(entries, contacts: []).map(\.name) == ["Ben"])
        let book = EmailBook(file: temporary())
        book.keep(EmailPerson(name: "Maria", address: "maria@example.com"), contact: "one")
        book.removeContact("one")
        #expect(book.entries.isEmpty)
    }

    @Test func removingAContactCallsTheHook() {
        let store = RecipientStore(file: temporary("recipients.json"))
        var removed: [String] = []
        store.onRemove = { removed.append($0.link) }
        store.remove(contact("Maria", "one"))
        #expect(removed == ["one"])
    }

    @Test func aContactIsOfferedByNameOnlyWhenThereIsNoDoubt() {
        let maria = contact("María", "one")
        #expect(KeptAddresses.contact(named: "maria ", contacts: [maria], entries: []) == maria)
        #expect(KeptAddresses.contact(named: "Maria", contacts: [maria, contact("Maria", "two")], entries: []) == nil)
        #expect(KeptAddresses.contact(named: "", contacts: [maria], entries: []) == nil)
        let taken = [EmailEntry(name: "María", address: "a@example.com", contact: "one")]
        #expect(KeptAddresses.contact(named: "Maria", contacts: [maria], entries: taken) == nil)
    }

    @Test func theContactsOwnFormAndLinkDoNotCarryAnAddress() throws {
        let data = try JSONEncoder().encode(contact("Maria", "one"))
        let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys.sorted()
        #expect(keys == ["link", "name"])
        #expect(RecipientLink.write(contact("Maria", "one")) == "one#Maria")
    }

    @Test func anEntryWithoutAContactStillDecodes() throws {
        let data = Data(#"[{"address":"a@example.com","name":"Ana"}]"#.utf8)
        let read = try JSONDecoder().decode([EmailEntry].self, from: data)
        #expect(read == [EmailEntry(name: "Ana", address: "a@example.com")])
    }
}
