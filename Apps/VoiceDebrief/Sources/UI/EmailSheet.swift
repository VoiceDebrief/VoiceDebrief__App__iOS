import MessageUI
import SwiftUI
import Translation
import UIKit

/// "Email" on a note: what goes, who it is for, and a button that opens Apple's mail draft. The person
/// presses Send there. "Use another app" opens the share sheet with the same content, and where Apple Mail
/// has no account that is the only way.
struct EmailSheet: View {
    let noteId: String
    let session: DebriefSession
    /// For the sample launch: whether to show the draft button whatever the simulator says.
    private let mailReady: Bool
    /// "Share in another language": no address and no Mail draft, only the share sheet.
    private let shareOnly: Bool
    /// The language it goes in.
    @State private var language: SendLanguage
    @State private var both = false
    @State private var translator = Translator()
    /// The sample launch's invented translation; nil in the app.
    private let sampleAnswers: [String: String]?
    @State private var person: EmailPerson?
    /// Never stored: every opening starts from the same choice.
    @State private var choice = EmailChoice()
    @State private var typing = false
    /// The picker is asked for from the form and the draft from the button, each with its own anchor.
    @State private var pickRequest: SystemRequest?
    @State private var draftRequest: SystemRequest?
    @State private var otherRequest: SystemRequest?
    /// Nil until the person edits the subject: the suggestion then follows what is switched on.
    @State private var typedSubject: String?
    @State private var outcome: EmailOutcome?
    @State private var problem: String?
    @State private var pdfBytes = 0
    @AppStorage("vd.textStyle") private var styleRaw = TextStyle.work.rawValue
    @Environment(\.dismiss) private var dismiss

    private let book = EmailBook.shared
    private let recipients = RecipientStore.shared
    private let languages = LanguageBook.shared

    init(noteId: String, session: DebriefSession, person: EmailPerson? = nil, mailReady: Bool? = nil,
         shareOnly: Bool = false, languageId: String = "", sampleAnswers: [String: String]? = nil) {
        self.noteId = noteId
        self.session = session
        self.shareOnly = shareOnly
        self.mailReady = !shareOnly && (mailReady ?? MFMailComposeViewController.canSendMail())
        self.sampleAnswers = sampleAnswers
        _language = State(initialValue: SendLanguage(id: languageId))
        _person = State(initialValue: person)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let note = session.store.note(noteId) {
                    form(note)
                } else {
                    ContentUnavailableView("This note is no longer on this device", systemImage: "tray")
                }
            }
            .onAppear { ShareFolder.removeLeftOvers() }
            .onChange(of: person) { old, new in choice.personChanged(from: old, to: new) }
            .navigationTitle(shareOnly ? "Share in a language" : "Email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var languageId: String { language.id }

    private var recordingURL: URL? { session.store.audioURL(for: noteId) }

    private var recordingBytes: Int {
        recordingURL.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
    }

    private func form(_ note: Note) -> some View {
        let available = EmailAvailable.of(note, hasRecording: recordingURL != nil)
        let chosen = choice.limited(to: available)
        let going = plan(note, chosen: chosen)
        // With nothing to ask the translator (fixed words only, a typed subject) it is still the translated form.
        let made = going.flatMap { translator.has($0.job) ? $0.made(translator.answers) : nil }
        return Form {
            contentsSection(note, available: available, chosen: chosen)
            subjectSection(note, chosen: chosen, made: made)
            if shareOnly { forSection } else { toSection }
            SendInSection(languageId: Binding(get: { languageId }, set: { language.pick($0); rememberLanguage() }),
                          both: $both, sourceLocale: note.run.localeId, translator: translator, made: made,
                          layout: note.infographic?.layout, seconds: note.run.audioSeconds, recording: chosen.recording)
        }
        .translationTask(translator.configuration) { translation in
            await translator.run(translation)
        }
        .task(id: going?.job) {
            translator.preset = sampleAnswers
            await translator.start(going?.job)
        }
        .task { await LanguageList.shared.load() }
        // Behind the whole form, not in a row: a row is made again as the choice changes.
        .background(SystemSheet(request: pickRequest, onPick: { choose($0) }))
        .safeAreaInset(edge: .bottom) { bottomBar(note, chosen: chosen, plan: going, made: made) }
        .task(id: note.infographic) { pdfBytes = infographicPDF(note)?.count ?? 0 }
    }

    // MARK: What goes

    @ViewBuilder private func contentsSection(_ note: Note, available: EmailAvailable, chosen: EmailChoice) -> some View {
        let attached = (chosen.recording ? recordingBytes : 0) + (chosen.infographic ? pdfBytes : 0)
        Section {
            if available.debrief { Toggle("Debrief, as text", isOn: $choice.debrief) }
            if available.infographic {
                Toggle("Infographic, as a PDF", isOn: $choice.infographic)
                if let info = note.infographic, info.words != ShownWordsCache.of(note).fingerprint {
                    Label("The infographic was made from earlier words.", systemImage: Icon.warning)
                        .font(.footnote)
                        .foregroundStyle(DS.Palette.amber)
                }
            }
            if available.recording { Toggle("Recording, \(Self.size(recordingBytes))", isOn: $choice.recording) }
            if available.transcript { Toggle("Transcript, as text", isOn: $choice.transcript) }
            if let warning = EmailSize.of(bytes: attached).warning {
                Label(warning, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
            }
        } header: {
            Text("What goes in it")
        } footer: {
            if available.recording {
                Text("A recording can be a large attachment. It is off each time until you switch it on.")
            }
        }
    }

    private func subjectSection(_ note: Note, chosen: EmailChoice, made: Outgoing?) -> some View {
        let suggested = made?.subject ?? EmailRules.suggestedSubject(note, choice: chosen, words: GlossaryStore.shared.rules)
        let ownWords = plan(note, chosen: chosen) != nil && !subjectIsOurs(note)
        return Section {
            TextField("Subject", text: Binding(get: { typedSubject ?? suggested },
                                               set: { typedSubject = $0 == suggested ? nil : $0 }), axis: .vertical)
        } header: {
            Text("Subject")
        } footer: {
            if ownWords { Text("The subject is in your own words and is not translated.") }
        }
    }

    // MARK: The language

    /// A subject the person typed, or their own title, stays as they wrote it.
    private func subjectIsOurs(_ note: Note) -> Bool {
        typedSubject == nil && NoteTitle.tidied(note.customTitle) == nil
    }

    /// What is to be translated; nil when it goes as written.
    private func plan(_ note: Note, chosen: EmailChoice) -> OutgoingPlan? {
        guard !languageId.isEmpty, languageId != TranslationTarget.id(ofLocale: note.run.localeId) else { return nil }
        let words = GlossaryStore.shared.rules
        let subject = subjectIsOurs(note) ? EmailRules.suggestedSubject(note, choice: chosen, words: words) : nil
        return OutgoingPlan(
            sourceLocale: note.run.localeId, target: languageId, both: both,
            debrief: chosen.debrief ? EmailRules.debrief(of: note) : nil,
            transcript: chosen.transcript ? transcriptText(note) : nil,
            infographic: chosen.infographic && note.infographic?.layout != nil ? note.infographic : nil,
            subject: subject == EmailRules.neutralSubject ? nil : subject,
            names: KnownNames.of(note))
    }

    private func transcriptText(_ note: Note) -> String {
        note.transcriptText(style: TextStyle(rawValue: styleRaw) ?? .work, words: GlossaryStore.shared.rules)
    }

    /// The key a person's language is kept under; nil for somebody the app does not keep.
    private func languageKey(_ person: EmailPerson?) -> String? {
        guard let person else { return nil }
        return KeptAddresses.holding(person.address, in: KeptAddresses.offered(book.entries, contacts: recipients.added))?.entry.id
    }

    /// "As written" leaves what is remembered alone: forgetting it has its own button.
    private func rememberLanguage() {
        if !languageId.isEmpty, let key = languageKey(person) { languages.set(languageId, for: key) }
    }

    /// Takes an address off the list; a language kept for it alone goes too.
    private func forget(_ entry: EmailEntry) {
        book.remove(entry)
        if entry.contact == nil { languages.set(nil, for: entry.id) }
    }

    /// Where nothing is addressed here: a contact whose language to start from.
    @ViewBuilder private var forSection: some View {
        let withLanguage = recipients.added.filter { languages.language(for: $0.link) != nil }
        if !withLanguage.isEmpty {
            Section("For") {
                ForEach(withLanguage) { contact in
                    Button("\(contact.name): \(LanguageList.shared.target(languages.language(for: contact.link) ?? "").menuName)") {
                        language.pick(languages.language(for: contact.link) ?? "")
                    }
                }
            }
        }
    }

    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: Who it is for

    @ViewBuilder private var toSection: some View {
        let kept = KeptAddresses.offered(book.entries, contacts: recipients.added)
        Section {
            if let person {
                chosenRows(person, kept: kept)
            } else {
                Button { pickRequest = SystemRequest(.contacts) } label: {
                    Label("Choose from Contacts", systemImage: "person.crop.circle")
                }
                Button { typing.toggle() } label: { Label("Type an address", systemImage: "keyboard") }
                if typing {
                    TypedAddressRows(asksName: true) { choose($0) }
                }
            }
        } header: {
            Text("To")
        } footer: {
            Text("The app does not ask for your contacts. It gets only the name and address you choose.")
        }
        if person == nil, !kept.isEmpty {
            Section {
                ForEach(kept) { item in
                    Button { choose(item.person) } label: { addressLines(item.person) }
                        .swipeActions {
                            Button("Remove", role: .destructive) { forget(item.entry) }
                        }
                }
            } header: {
                Text("Kept addresses")
            } footer: {
                Text("Kept in this app only. Swipe one to remove it.")
            }
        }
    }

    @ViewBuilder private func chosenRows(_ person: EmailPerson, kept: [KeptAddress]) -> some View {
        addressLines(person)
        if let held = KeptAddresses.holding(person.address, in: kept) {
            Button("Stop keeping this address") { forget(held.entry) }
        } else {
            if let contact = KeptAddresses.contact(named: person.name, contacts: recipients.added, entries: book.entries) {
                Button("Keep with your contact \(contact.name)") {
                    book.keep(person, contact: contact.link)
                    // The language chosen now, else the one the contact already has.
                    if languageId.isEmpty {
                        language.personChosen(remembered: languages.language(for: contact.link))
                    } else {
                        rememberLanguage()
                    }
                }
            }
            Button("Keep this address in the app") { book.keep(person); rememberLanguage() }
        }
        if languageId.isEmpty, let key = languageKey(person), let theirs = languages.language(for: key) {
            Button("Forget their language (\(LanguageList.shared.target(theirs).menuName))") { languages.set(nil, for: key) }
        }
        Button("Choose someone else") {
            self.person = nil
            outcome = nil
        }
    }

    private func addressLines(_ person: EmailPerson) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !person.name.isEmpty { Text(person.name).foregroundStyle(Color.primary) }
            Text(person.address)
                .font(person.name.isEmpty ? .body : .footnote)
                .foregroundStyle(person.name.isEmpty ? Color.primary : Color.secondary)
        }
    }

    private func choose(_ chosen: EmailPerson) {
        person = chosen
        // Their remembered language is the starting choice, and it is shown in the form.
        language.personChosen(remembered: languageKey(chosen).flatMap { languages.language(for: $0) })
        typing = false
        outcome = nil
    }

    // MARK: Opening it

    private func bottomBar(_ note: Note, chosen: EmailChoice, plan: OutgoingPlan?, made: Outgoing?) -> some View {
        // Nothing goes in a language before its translation is on the screen.
        let translated = translator.has(plan?.job)
        let wait = EmailRules.waitReason(note, recordingRunning: session.recordingNote != nil,
                                         writing: session.workingText(for: noteId) != nil)
        let main = EmailRoute.main(mailReady: mailReady)
        return VStack(spacing: 8) {
            small(shareOnly ? "What you share is not encrypted the way the app's own sending is."
                  : "Email is not encrypted the way the app's own sending is: mail services on the way can read it.")
            if !translated { small("The translation is not ready. Choose As written to send the original.") }
            if !mailReady, !shareOnly {
                small("Apple Mail has no account here, so choose the mail app and the person there.")
            }
            if let person {
                Button("Copy the address") { UIPasteboard.general.string = person.address }
                    .font(.footnote)
            }
            if let wait { small(wait) }
            if chosen.isEmpty { small("Switch on at least one thing to send.") }
            if let problem { small(problem) }
            if let outcome { Text(outcome.words).font(.footnote.weight(.semibold)).multilineTextAlignment(.center) }
            Button { openDraft(note, chosen: chosen, route: main, made: made) } label: {
                Label(mailReady ? "Open the draft" : "Open the share sheet", systemImage: mailReady ? "envelope" : "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!translated || !main.canOpen(nothingChosen: chosen.isEmpty, hasPerson: person != nil, waiting: wait != nil))
            .background(SystemSheet(request: draftRequest, onOutcome: { finished($0) }))
            if let other = EmailRoute.other(mailReady: mailReady) {
                Button("Use another app") { openDraft(note, chosen: chosen, route: other, made: made) }
                    .font(.footnote)
                    .disabled(!translated || !other.canOpen(nothingChosen: chosen.isEmpty, hasPerson: person != nil, waiting: wait != nil))
                    .background(SystemSheet(request: otherRequest, onOutcome: { finished($0) }))
                small("For Gmail or another mail app: choose the person there.")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func finished(_ result: EmailOutcome) {
        outcome = result
        if result.handedOn {
            choice.recording = false
            choice.transcript = false
        }
    }

    private func infographicPDF(_ note: Note) -> Data? {
        guard let info = note.infographic, let layout = info.layout else { return nil }
        return InfographicExport.pdf(info, layout: layout, seconds: note.run.audioSeconds)
    }

    private func openDraft(_ note: Note, chosen: EmailChoice, route: EmailRoute, made: Outgoing?) {
        outcome = nil
        problem = nil
        let debrief: String? = made != nil ? made?.debrief : (chosen.debrief ? EmailRules.debrief(of: note) : nil)
        let transcript: String? = made != nil ? made?.transcript : (chosen.transcript ? transcriptText(note) : nil)
        let subject = EmailRules.subject(typed: typedSubject ?? made?.subject, note: note, choice: chosen, words: GlossaryStore.shared.rules)
        var pdf: Data?
        var originalPDF: Data?
        if chosen.infographic {
            if let made, let info = made.infographic, let layout = info.layout {
                pdf = InfographicExport.pdf(info, layout: layout, seconds: note.run.audioSeconds, labels: made.labels)
                if both { originalPDF = infographicPDF(note) }
            } else {
                pdf = infographicPDF(note)
            }
            guard pdf != nil, !(made != nil && both && originalPDF == nil) else {
                problem = "The infographic could not be made into a PDF, so nothing was opened."
                return
            }
        }
        var folder: URL?
        do {
            if route == .mail {
                guard let person else { return }
                var files: [MailDraft.File] = []
                if let pdf {
                    files.append(.init(data: pdf, type: EmailAttachment.infographicType, name: EmailAttachment.infographicName))
                }
                if let originalPDF {
                    files.append(.init(data: originalPDF, type: EmailAttachment.infographicType, name: EmailAttachment.originalInfographicName))
                }
                if chosen.recording, let url = recordingURL {
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    files.append(.init(data: data, type: AttachmentType.of(url), name: EmailAttachment.recordingName(for: url)))
                }
                draftRequest = SystemRequest(.mail(MailDraft(to: person.address, subject: subject,
                                                             html: EmailText.html(debrief: debrief, transcript: transcript),
                                                             files: files)))
            } else {
                var files: [URL] = []
                if pdf != nil || chosen.recording {
                    let scratch = try ShareFolder.make()
                    folder = scratch
                    if let pdf {
                        let url = scratch.appending(path: EmailAttachment.infographicName)
                        try pdf.write(to: url)
                        files.append(url)
                    }
                    if let originalPDF {
                        let url = scratch.appending(path: EmailAttachment.originalInfographicName)
                        try originalPDF.write(to: url)
                        files.append(url)
                    }
                    if chosen.recording, let source = recordingURL {
                        let url = scratch.appending(path: EmailAttachment.recordingName(for: source))
                        try FileManager.default.copyItem(at: source, to: url)
                        files.append(url)
                    }
                }
                let text = EmailText.plain(title: subject, debrief: debrief, transcript: transcript)
                let request = SystemRequest(.share(ShareDraft(text: text, files: files, folder: folder)))
                // Each button has its own anchor, so that an iPad's popover points at the one pressed.
                if mailReady { otherRequest = request } else { draftRequest = request }
            }
        } catch {
            ShareFolder.remove(folder)
            problem = "A file could not be prepared, so nothing was opened."
        }
    }
}

/// Name (where asked) and address typed by hand, with the simple check.
struct TypedAddressRows: View {
    let asksName: Bool
    let use: (EmailPerson) -> Void
    @State private var name = ""
    @State private var address = ""

    var body: some View {
        if asksName {
            TextField("Name (optional)", text: $name)
                .textContentType(.name)
        }
        TextField("Email address", text: $address)
            .textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        if !address.isEmpty, !EmailAddressCheck.isSound(address) {
            Text("That does not look like an email address yet.").font(.footnote).foregroundStyle(.secondary)
        }
        Button("Use this address") {
            use(EmailPerson(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            address: EmailAddressCheck.tidied(address)))
        }
        .disabled(!EmailAddressCheck.isSound(address))
    }
}

/// On a contact's page: the email address kept for them, to add, change or remove.
struct ContactEmailSection: View {
    let recipient: Recipient
    private let book = EmailBook.shared
    @State private var typing = false
    @State private var request: SystemRequest?

    var body: some View {
        let address = book.address(forContact: recipient.link)
        Section {
            if let address {
                LabeledContent("Email", value: address)
            }
            Button(address == nil ? "Choose an email from Contacts" : "Change it from Contacts") {
                request = SystemRequest(.contacts)
            }
            .background(SystemSheet(request: request, onPick: { keep($0.address) }))
            Button(address == nil ? "Type an email address" : "Type a different address") { typing.toggle() }
            if typing {
                TypedAddressRows(asksName: false) { keep($0.address) }
            }
            if let address {
                Button("Remove the email address", role: .destructive) {
                    book.remove(EmailEntry(name: recipient.name, address: address, contact: recipient.link))
                }
            }
        } header: {
            Text("Email")
        } footer: {
            Text("Used only when you email a note. Kept in this app: it is not in their link or QR code, and sending a note to them in the app does not use it.")
        }
    }

    private func keep(_ address: String) {
        book.keep(EmailPerson(name: recipient.name, address: address), contact: recipient.link)
        typing = false
    }
}
