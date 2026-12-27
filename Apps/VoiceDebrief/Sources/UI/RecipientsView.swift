import PhotosUI
import SwiftUI
import SGitPeople
import VisionKit

/// Contacts: people who get your notes, encrypted so only they can read them. One sentence says what a
/// contact is, one button adds one, your own invite is one row away.
struct RecipientsView: View {
    private let recipients = RecipientStore.shared
    @State private var adding = false
    @Environment(\.features) private var features

    var body: some View {
        List {
            Section {
                Text("A contact is someone who gets your notes, encrypted so only they can read them.")
                    .font(.callout)
                Button {
                    adding = true
                } label: {
                    Label("Add person", systemImage: "person.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }

            Section {
                if recipients.added.isEmpty {
                    Text("Nobody added yet. To add someone you need their QR code or invite link: ask them to show you theirs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(recipients.added) { recipient in
                    NavigationLink {
                        RecipientDetailView(recipient: recipient)
                    } label: {
                        row(recipient, detail: nil)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            recipients.remove(recipient)
                            CreditLedger.shared.charge(.removeRecipient)
                        }
                    }
                }
                if features.shows(.claude), let builtIn = recipients.builtIn {
                    NavigationLink {
                        RecipientDetailView(recipient: builtIn)
                    } label: {
                        row(builtIn, detail: "A test recipient built into this test build")
                    }
                }
            } header: {
                Text("People")
            } footer: {
                Text("A note sent to a contact is encrypted on this device to their key. Nobody else can read it, including the server that carries it.")
            }

            Section {
                NavigationLink {
                    MyInviteView()
                } label: {
                    Label("My invite", systemImage: "qrcode")
                }
            } footer: {
                Text("Your own QR code and link, to show or send to someone.")
            }
        }
        .readableWidth()
        .navigationTitle("Contacts")
        .sheet(isPresented: $adding) { AddPersonSheet() }
    }

    private func row(_ recipient: Recipient, detail: String?) -> some View {
        HStack(spacing: DS.Space.s) {
            AvatarView(AvatarSubject(recipient: recipient), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(recipient.name)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// How to add somebody: three big choices (scan their QR code, choose a picture of it, paste their invite
/// link). Shown over whichever screen asked, so the person comes back to it. Nothing is read from the
/// address book.
struct AddPersonSheet: View {
    var onAdded: () -> Void = {}
    private let recipients = RecipientStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var link = ""
    @State private var pasting = false
    @State private var scanning = false
    @State private var picked: PhotosPickerItem?
    @State private var message = ""

    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("To add someone you need their QR code or invite link first. Ask them to show you theirs.")
                        .font(.callout)
                    Text("No code? Record first, then press Share on the note to email it.")
                        .font(.callout)
                    TextField("Their name (optional)", text: $name)
                        .voiceInput($name)
                }
                Section {
                    if canScan {
                        choice("Scan their QR code", systemImage: "qrcode.viewfinder") { scanning = true }
                    }
                    PhotosPicker(selection: $picked, matching: .images) {
                        bigLabel("Choose a QR picture", systemImage: "photo")
                    }
                    choice("Paste their invite link", systemImage: "doc.on.clipboard") { pasting.toggle() }
                    if pasting {
                        TextField("Paste the invite link here", text: $link, axis: .vertical)
                            .lineLimit(1...3)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.footnote.monospaced())
                        Button("Add from the pasted link") { take(link, from: "That text") }
                            .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if !message.isEmpty {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("It lets you send them notes. It can't be used to read anything.")
                }
            }
            .navigationTitle("Add person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    QRScanner { text in
                        scanning = false
                        take(text, from: "That QR code")
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Scan a QR code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } }
                    }
                }
            }
            .onChange(of: picked) { _, item in
                guard let item else { return }
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    let text = data.flatMap { QRCode.read(imageData: $0) }
                    picked = nil
                    if let text {
                        take(text, from: "That QR code")
                    } else {
                        message = "No QR code was found in that picture."
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func bigLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func choice(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { bigLabel(title, systemImage: systemImage) }
    }

    private func take(_ text: String, from what: String) {
        if recipients.add(name: name.trimmingCharacters(in: .whitespacesAndNewlines), text: text) {
            CreditLedger.shared.charge(.addRecipient)
            onAdded()
            dismiss()
        } else if text.contains(DeveloperLane.builtInLink) {
            message = "That is the developer's lane, which this build already has."
        } else {
            message = "\(what) is not an invite for sending notes."
        }
    }
}

/// Your own invite: the public half of your identity as a QR code and a link, to show or send. It is not
/// secret and cannot read anything. Receiving notes from other people in this app is not built.
struct MyInviteView: View {
    private let book = IdentityBook.shared

    var body: some View {
        List {
            if let user = book.user, let code = try? PKI.keyCode(user) {
                let link = "https://pki.sgit.ai/send/#" + code
                Section {
                    if let image = IdentityQRCode.image(for: link) {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 320)
                            .frame(maxWidth: .infinity)
                            .padding(8)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("Your invite as a QR code")
                    }
                    ShareLink("Share my invite link", item: link)
                } footer: {
                    Text("Your public key, on pki.sgit.ai's page for sending you something only you can read. It is not secret and cannot read anything. This app does not receive notes from other people yet: today the link is for people who use sgit.")
                }
            } else {
                Section {
                    Text("You have no identity on this device yet, so there is no invite to show. Make one under Identity, then come back.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .readableWidth()
        .navigationTitle("My invite")
        .navigationBarTitleDisplayMode(.inline)
        .task { book.refresh() }
    }
}

/// One recipient: where their lane is, the key notes are encrypted to, and their QR code, so that
/// they can be passed on to somebody else.
struct RecipientDetailView: View {
    let recipient: Recipient
    private let recipients = RecipientStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: recipient.name)
                if let lane = recipient.lane {
                    LabeledContent("Lane", value: lane.vault)
                    LabeledContent("Key", value: lane.fingerprint)
                }
            } footer: {
                Text("Check the key with them if it matters: it is what decides who can read what you send.")
            }
            Section {
                if let code = QRCode.image(for: RecipientLink.write(recipient)) {
                    Image(uiImage: code)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 320)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("QR code for this recipient's lane")
                }
                ShareLink("Share their link", item: RecipientLink.write(recipient))
            } header: {
                Text("Pass them on")
            } footer: {
                Text("Anybody with this code can send to \(recipient.name). Nobody can read with it.")
            }
            if !recipients.isBuiltIn(recipient) {
                ContactEmailSection(recipient: recipient)
                ContactLanguageSection(recipient: recipient)
                Section {
                    Button("Remove", role: .destructive) {
                        recipients.remove(recipient)
                        CreditLedger.shared.charge(.removeRecipient)
                        dismiss()
                    }
                }
            }
        }
        .readableWidth()
        .navigationTitle(recipient.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The camera, looking for a QR code. Reports the first one it reads.
struct QRScanner: UIViewControllerRepresentable {
    let onRead: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRead: onRead) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced,
                                                recognizesMultipleItems: false,
                                                isHighFrameRateTrackingEnabled: false,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onRead: (String) -> Void
        private var done = false

        init(onRead: @escaping (String) -> Void) { self.onRead = onRead }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue {
                    done = true
                    dataScanner.stopScanning()
                    onRead(text)
                    return
                }
            }
        }
    }
}

/// What a send of this note is doing, in one line: queued, sending, trying again, sent or failed.
/// Nothing at all when nothing is happening. (The send buttons are in the note's ⋯ menu: `SendMenuItems`.)
struct SendStatusView: View {
    let noteId: String
    let session: DebriefSession

    @ViewBuilder
    var body: some View {
        if let name = session.queuedSends[noteId] {
            HStack(spacing: 8) {
                Label("Will be sent to \(name == RecipientStore.builtInName ? "the developer" : name) as soon as it is finished", systemImage: "clock")
                    .font(.footnote)
                Spacer()
                Button("Cancel") { session.cancelQueuedSend(noteId) }
                    .font(.footnote)
            }
            .padding(.horizontal, 16)
        } else {
            switch session.sharing(for: noteId) {
            case .sending(let done, let total):
                HStack(spacing: 8) {
                    ProgressView()
                    Text(total > 0 ? "Sending part \(done) of \(total)" : "Encrypting").font(.footnote)
                }
                .padding(.horizontal, 16)
            case .sent(let count):
                Label("Sent, in \(count) encrypted messages", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.green)
                    .padding(.horizontal, 16)
            case .retrying(let attempt, let of, let next, _):
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                    Text("No connection. Try \(attempt) of \(of) \(Text(next, style: .relative))").font(.footnote)
                    Spacer()
                    Button("Try now") { session.tryAgainNow(noteId) }.font(.footnote)
                }
                .padding(.horizontal, 16)
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.red)
                    .padding(.horizontal, 16)
            case .idle:
                if let why = session.store.note(noteId)?.sendProblem {
                    Label("Not sent: \(why)", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(DS.Palette.red)
                        .padding(.horizontal, 16)
                }
            }
        }
    }
}

/// The send choices in a note's ⋯ menu: one entry per contact you added, then Claude (developer), which asks
/// first. A note that is not finished yet is sent the moment it is.
struct SendMenuItems: View {
    let noteId: String
    let session: DebriefSession
    @Binding var confirmingBuiltIn: Bool
    @Binding var sendingAgain: Recipient?
    private let recipients = RecipientStore.shared
    @Environment(\.features) private var features

    private var sending: Bool {
        if case .sending = session.sharing(for: noteId) { return true }
        return false
    }

    /// Said on the menu entry, so that a picture kept on the note does not go unseen.
    private var extras: String {
        SendContents.extras(picture: session.store.pictureURL(for: noteId) != nil, line: session.store.line(for: noteId) != nil)
    }

    var body: some View {
        ForEach(recipients.added) { recipient in
            let sent = session.store.note(noteId)?.wasSent(to: recipient.name) ?? false
            Button {
                if sent { sendingAgain = recipient } else { session.send(noteId: noteId, to: recipient) }
            } label: {
                Label(sent ? "Sent to \(recipient.name)" : "Send to \(recipient.name)\(extras)", systemImage: sent ? "checkmark" : "paperplane.fill")
            }
            .disabled(sending || recipient.lane == nil || session.queuedSends[noteId] != nil)
        }
        if features.shows(.claude), recipients.builtIn != nil {
            Button {
                confirmingBuiltIn = true
            } label: {
                Label("Send to Claude (developer)", systemImage: "paperplane")
            }
            .disabled(sending || session.queuedSends[noteId] != nil)
        }
    }
}

extension DebriefSession {
    /// What a send of this note would carry now, in words.
    func sendContents(_ noteId: String) -> String {
        guard let note = store.note(noteId) else { return "note" }
        return SendContents.describe(note, picture: store.pictureURL(for: noteId) != nil, line: store.line(for: noteId) != nil)
    }
}

extension View {
    /// The two questions a send can ask: "again?" for a note already sent, and the developer's first-time ask.
    func sendAlerts(noteId: String, session: DebriefSession, confirmingBuiltIn: Binding<Bool>, sendingAgain: Binding<Recipient?>) -> some View {
        self
            .alert("Send this note again?", isPresented: Binding(get: { sendingAgain.wrappedValue != nil }, set: { if !$0 { sendingAgain.wrappedValue = nil } })) {
                Button("Send again") {
                    if let recipient = sendingAgain.wrappedValue { session.send(noteId: noteId, to: recipient) }
                    sendingAgain.wrappedValue = nil
                }
                Button("Cancel", role: .cancel) { sendingAgain.wrappedValue = nil }
            } message: {
                Text("It was already sent to \(sendingAgain.wrappedValue?.name ?? "them"). Sending it again sends another copy of the \(session.sendContents(noteId)), and is charged again.")
            }
            .alert("Send this note to the developer of this test build?", isPresented: confirmingBuiltIn) {
                Button("Send the \(session.sendContents(noteId))") {
                    if let recipient = RecipientStore.shared.builtIn { session.send(noteId: noteId, to: recipient) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It is encrypted on this device to the key \(DeveloperLane.builtInFingerprint). The server that carries it cannot read it.")
            }
    }
}
