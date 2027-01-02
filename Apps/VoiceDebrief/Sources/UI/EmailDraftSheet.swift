import MessageUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The email of one card: who it is for, its words, what to check in them, ways to change it and files to go with
/// it. "Open in Mail" opens Apple's draft, where the person presses Send.
struct EmailDraftSheet: View {
    let noteId: String
    let ask: EmailAsk
    let session: DebriefSession
    var sampleReach: DebriefReach? = nil
    private let mailReady: Bool
    @State private var person: EmailPerson?
    @State private var subject = ""
    @State private var text = ""
    @State private var files: [PickedFile] = []
    @State private var pickingFiles = false
    @State private var typing = false
    @State private var loaded = false
    @State private var pickRequest: SystemRequest?
    @State private var draftRequest: SystemRequest?
    @State private var otherRequest: SystemRequest?
    @State private var outcome: EmailOutcome?
    @State private var problem: String?
    @AppStorage(OnlineDebriefConsent.enabledKey) private var onlineOn = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var onlineVersion = 0
    @Environment(\.dismiss) private var dismiss

    private let book = EmailBook.shared
    private let recipients = RecipientStore.shared
    private var writer: EmailWriter { .shared }

    init(noteId: String, ask: EmailAsk, session: DebriefSession, sampleReach: DebriefReach? = nil,
         person: EmailPerson? = nil, mailReady: Bool? = nil) {
        self.noteId = noteId
        self.ask = ask
        self.session = session
        self.sampleReach = sampleReach
        self.mailReady = mailReady ?? MFMailComposeViewController.canSendMail()
        _person = State(initialValue: person)
    }

    private var key: String { EmailWriter.key(noteId, ask.id) }
    private var writing: Bool { writer.working.contains(key) }
    private var words: EmailWords { EmailWords(subject: subject, body: text) }

    var body: some View {
        NavigationStack {
            Group {
                if let note = session.store.note(noteId) {
                    form(note)
                } else {
                    ContentUnavailableView("This note is no longer on this device", systemImage: "tray")
                }
            }
            .navigationTitle(EmailCardWords.title(ask))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func form(_ note: Note) -> some View {
        let card = (note.emails ?? EmailCards())[ask.id]
        return Form {
            toSection
            emailSection(card)
            if !words.isEmpty, !writing {
                checkSection(note, card: card)
                changeSection(note, card: card)
            }
            filesSection
        }
        // Behind the whole form, not in a row: a row is made again as it changes.
        .background(SystemSheet(request: pickRequest, onPick: { choose($0) }))
        .safeAreaInset(edge: .bottom) { bottomBar(note) }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { add($0) }
        .onAppear { load(card) }
        .onChange(of: card.draft) { _, new in
            // What a model wrote while the sheet is open. The person's own typing is the same as what is kept.
            guard let new, new != words else { return }
            subject = new.subject
            text = new.body
        }
        .task(id: words) {
            // Kept as it is typed, a moment after the last key.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { keep() }
        }
        .onDisappear { keep() }
    }

    private func load(_ card: EmailCard) {
        guard !loaded else { return }
        loaded = true
        ShareFolder.removeLeftOvers()
        if let draft = card.draft {
            subject = draft.subject
            text = draft.body
        }
        if person == nil { person = EmailPeople.known(ask.name, in: KeptAddresses.offered(book.entries, contacts: recipients.added)) }
    }

    /// Nothing is kept while a model is writing, so that an older text cannot land on a newer one.
    private func keep() {
        guard loaded, !writing else { return }
        let now = words
        session.store.setEmailCard(noteId, ask) { card in
            guard card.draft != nil || !now.isEmpty || !now.subject.isEmpty else { return }
            card.subject = now.subject
            card.body = now.body
        }
    }

    // MARK: Who and what

    private var toSection: some View {
        let kept = KeptAddresses.offered(book.entries, contacts: recipients.added)
        return Section {
            if let person {
                VStack(alignment: .leading, spacing: 2) {
                    if !person.name.isEmpty { Text(person.name) }
                    Text(person.address).font(person.name.isEmpty ? .body : .footnote)
                        .foregroundStyle(person.name.isEmpty ? Color.primary : Color.secondary)
                }
                if KeptAddresses.holding(person.address, in: kept) == nil {
                    Button(PageWords.keep) {
                        book.keep(person, contact: KeptAddresses.contact(named: person.name, contacts: recipients.added, entries: book.entries)?.link)
                    }
                }
                Button(PageWords.someoneElse) { self.person = nil }
            } else {
                Button { pickRequest = SystemRequest(.contacts) } label: {
                    Label(PageWords.contacts, systemImage: "person.crop.circle")
                }
                Button { typing.toggle() } label: { Label(PageWords.type, systemImage: "keyboard") }
                if typing { TypedAddressRows(asksName: true) { choose($0) } }
                ForEach(kept) { item in
                    Button { choose(item.person) } label: { Text(item.name.isEmpty ? item.entry.address : "\(item.name), \(item.entry.address)") }
                }
            }
        } header: {
            Text(PageWords.to)
        } footer: {
            if person == nil { Text(PageWords.access) }
        }
    }

    private func choose(_ chosen: EmailPerson) {
        person = chosen
        typing = false
        outcome = nil
    }

    private func emailSection(_ card: EmailCard) -> some View {
        Section {
            if writing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Writing the email")
                }
            } else {
                TextField(PageWords.subject, text: $subject, axis: .vertical).font(.headline)
                TextField("The email", text: $text, axis: .vertical).lineLimit(5...)
                if let failed = writer.problems[key] {
                    Label(failed, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
                }
                if card.before != nil {
                    Button("Go back to how it was") {
                        // What was typed a moment ago is kept first. `onChange` of the draft puts it on the page.
                        keep()
                        session.store.setEmailCard(noteId, ask) { $0.goBack() }
                    }
                }
            }
        } header: {
            Text("The email")
        } footer: {
            if !ask.quote.isEmpty { Text("You said: “\(ask.quote)”") }
        }
    }

    @ViewBuilder private func checkSection(_ note: Note, card: EmailCard) -> some View {
        let listed = EmailCheck.toCheck(text)
        let shown = ShownWordsCache.of(note)
        let unsaid = EmailCheck.unsaid(text, said: shown.shown.lines.map(\.text).joined(separator: " "),
                                       language: SpokenNumbers.language(of: note.run.localeId))
        let missing = files.isEmpty && EmailCheck.speaksOfAnAttachment(text)
        let older = card.words != nil && card.words != shown.fingerprint
        if !listed.isEmpty || missing || older {
            Section("Check before you send") {
                if !listed.isEmpty { Text(listed.joined(separator: " · ")) }
                if !unsaid.isEmpty {
                    warning(Text("Not said in the note: \(unsaid.joined(separator: ", "))"))
                }
                if missing { warning(Text("It may speak of something attached, and nothing is attached yet.")) }
                if older { warning(Text("The note's words have changed since this was written.")) }
            }
        }
    }

    private func warning(_ text: Text) -> some View {
        Label { text } icon: { Image(systemName: Icon.warning) }
            .font(.footnote)
            .foregroundStyle(DS.Palette.amber)
    }

    // MARK: Changing it

    @ViewBuilder private func changeSection(_ note: Note, card: EmailCard) -> some View {
        let offer = offerNow(note)
        let written = card.language ?? (TranslationCheck.base(note.run.localeId) == "pt" ? "pt" : "en")
        if case .cannot = offer {
            EmptyView()
        } else {
            Section {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(EmailChange.all(now: written), id: \.name) { how in
                            Button(how.name) { change(how, offer) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .disabled(session.workingText(for: noteId) != nil)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                switch offer {
                case .write(let online): EmailCardWords.sendsChange(online: online)
                case .askOnline:
                    Text("What goes is this email's text, with anything you typed in it.").font(.footnote).foregroundStyle(DS.Palette.soft)
                    OnlineLine(about: .email)
                    OnlineUsesLine()
                case .cannot: EmptyView()
                }
            } header: {
                Text("Make it")
            }
        }
    }

    private func offerNow(_ note: Note) -> EmailOffer {
        _ = onlineOn
        _ = onlineVersion
        return EmailOffer.of(note, reach: sampleReach ?? DebriefReach.current, consentSince: OnlineDebriefConsent.since())
    }

    private func change(_ how: EmailChange, _ offer: EmailOffer) {
        guard !writing, let allowOnline = offer.pressed() else { return }
        keep()
        let old = words
        Task {
            await writer.change(noteId, ask, from: old, how, session: session, allowOnline: allowOnline)
        }
    }

    // MARK: Files

    private var filesSection: some View {
        Section {
            ForEach(files) { file in
                HStack {
                    Label(file.name, systemImage: "paperclip")
                    Spacer()
                    Text(EmailSheet.size(file.data.count)).foregroundStyle(.secondary)
                    Button { files.removeAll { $0.id == file.id } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Remove \(file.name)")
                }
            }
            Button { pickingFiles = true } label: { Label("Attach a file", systemImage: Icon.add) }
            if let warning = EmailSize.of(bytes: files.reduce(0) { $0 + $1.data.count }).warning {
                Label(warning, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
            }
        }
    }

    private func add(_ result: Result<[URL], any Error>) {
        problem = nil
        guard case .success(let urls) = result else { return }
        for url in urls {
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= PickedFile.largest, let data = try? Data(contentsOf: url) else {
                problem = String(localized: "\(url.lastPathComponent) could not be attached. It may be too large, or not on this device.")
                continue
            }
            files.append(PickedFile(name: PickedFile.free(url.lastPathComponent, among: files.map(\.name)), type: AttachmentType.of(url), data: data))
        }
    }

    // MARK: Opening it

    private func bottomBar(_ note: Note) -> some View {
        let wait = EmailRules.waitReason(note, recordingRunning: session.recordingNote != nil,
                                         writing: session.workingText(for: noteId) != nil)
        let ready = !words.isEmpty && !writing && wait == nil
        return VStack(spacing: 8) {
            if let wait { small(Text(wait)) }
            if let problem { small(Text(problem)) }
            if let outcome { Text(outcome.words).font(.footnote.weight(.semibold)).multilineTextAlignment(.center) }
            Button { openDraft(mailReady ? .mail : .share) } label: {
                Label(mailReady ? String(localized: "Open in Mail") : String(localized: "Open the share sheet"), systemImage: mailReady ? "envelope" : Icon.share)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!ready || (mailReady && person == nil))
            .background(SystemSheet(request: draftRequest, onOutcome: { finished($0) }))
            if mailReady {
                Button(PageWords.otherApp) { openDraft(.share) }
                    .font(.footnote)
                    .disabled(!ready)
                    .background(SystemSheet(request: otherRequest, onOutcome: { finished($0) }))
            } else {
                small(Text(PageWords.noAccount))
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func small(_ text: Text) -> some View {
        text.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private func finished(_ result: EmailOutcome) {
        outcome = result
        session.store.setEmailCard(noteId, ask) { $0.finished(result) }
    }

    private func openDraft(_ route: EmailRoute) {
        outcome = nil
        problem = nil
        keep()
        if route == .mail {
            guard let person else { return }
            draftRequest = SystemRequest(.mail(MailDraft(to: person.address, subject: subject, html: EmailText.letter(text),
                                                         files: files.map { .init(data: $0.data, type: $0.type, name: $0.name) })))
            return
        }
        var folder: URL?
        do {
            var urls: [URL] = []
            if !files.isEmpty {
                let scratch = try ShareFolder.make()
                folder = scratch
                for file in files {
                    let url = scratch.appending(path: file.name)
                    try file.data.write(to: url)
                    urls.append(url)
                }
            }
            let whole = subject.isEmpty ? text : subject + "\n\n" + text
            let request = SystemRequest(.share(ShareDraft(text: whole, files: urls, folder: folder)))
            if mailReady { otherRequest = request } else { draftRequest = request }
        } catch {
            ShareFolder.remove(folder)
            problem = String(localized: "A file could not be prepared, so nothing was opened.")
        }
    }
}

/// The words this page shares with the Email sheet, which is in English only: under names of their own, so that this
/// page can be in Portuguese without that one turning half so.
private enum PageWords {
    static let to = String(localized: "emailpage.to", defaultValue: "To")
    static let subject = String(localized: "emailpage.subject", defaultValue: "Subject")
    static let contacts = String(localized: "emailpage.contacts", defaultValue: "Choose from Contacts")
    static let type = String(localized: "emailpage.type", defaultValue: "Type an address")
    static let someoneElse = String(localized: "emailpage.someoneElse", defaultValue: "Choose someone else")
    static let keep = String(localized: "emailpage.keep", defaultValue: "Keep this address in the app")
    static let access = String(localized: "emailpage.access", defaultValue: "The app does not ask for your contacts. It gets only the name and address you choose.")
    static let noAccount = String(localized: "emailpage.noAccount", defaultValue: "Apple Mail has no account here, so choose the mail app and the person there.")
    static let otherApp = String(localized: "emailpage.otherApp", defaultValue: "Use another app")
}

/// A file chosen to go with an email. It is held only while the sheet is open.
struct PickedFile: Identifiable {
    /// More than this is refused by nearly every mail service.
    static let largest = 50_000_000

    let id = UUID()
    let name: String
    let type: String
    let data: Data

    /// "quote.pdf", then "quote 2.pdf": two files of one name would be one file in a folder.
    static func free(_ name: String, among taken: [String]) -> String {
        guard taken.contains(name) else { return name }
        let ending = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var number = 2
        while true {
            let tried = ending.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ending)"
            if !taken.contains(tried) { return tried }
            number += 1
        }
    }
}
