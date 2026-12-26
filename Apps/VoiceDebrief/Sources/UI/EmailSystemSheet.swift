import Contacts
import ContactsUI
import MessageUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One of Apple's own screens asked for: the contact picker, a mail draft, or the share sheet. Each press
/// makes a new request, and a request is shown once: a view made again does not open it a second time.
@MainActor
final class SystemRequest {
    enum Kind {
        case contacts
        case mail(MailDraft)
        case share(ShareDraft)
    }

    let kind: Kind
    var taken = false

    init(_ kind: Kind) { self.kind = kind }

    /// The temporary folder a share asks to be shown with.
    var folder: URL? {
        if case .share(let draft) = kind { return draft.folder }
        return nil
    }
}

struct MailDraft {
    struct File {
        let data: Data
        let type: String
        let name: String
    }

    let to: String
    let subject: String
    let html: String
    let files: [File]
}

struct ShareDraft {
    let text: String
    /// Copies made for this one share, all inside `folder`, which is deleted afterwards.
    let files: [URL]
    let folder: URL?
}

/// The temporary folder a share needs: the files under the names they should arrive with. It can hold a
/// copy of a recording, so it goes when the share ends or its sheet is torn down, and one left behind (the
/// app was closed) goes after an hour.
@MainActor
enum ShareFolder {
    /// Folders a window of this run is still using: never removed as left over.
    private static var inUse: Set<String> = []

    static func make() throws -> URL {
        removeLeftOvers()
        let name = EmailLeftovers.folderName(made: Date())
        let folder = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        inUse.insert(name)
        return folder
    }

    static func remove(_ folder: URL?) {
        guard let folder else { return }
        inUse.remove(folder.lastPathComponent)
        try? FileManager.default.removeItem(at: folder)
    }

    /// Run when the app starts and when the Email sheet opens.
    static func removeLeftOvers() {
        let manager = FileManager.default
        let names = (try? manager.contentsOfDirectory(atPath: manager.temporaryDirectory.path)) ?? []
        for name in names where EmailLeftovers.isLeftOver(name, now: Date(), inUse: inUse) {
            try? manager.removeItem(at: manager.temporaryDirectory.appending(path: name))
        }
    }
}

enum AttachmentType {
    static func of(_ url: URL) -> String {
        EmailAttachment.knownType(ending: url.pathExtension)
            ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }
}

/// The name and one address from what the picker hands over. Nothing else is read or kept.
private enum PickedContact {
    static func person(_ contact: CNContact, address: String?) -> EmailPerson? {
        var chosen = address
        if chosen == nil, contact.isKeyAvailable(CNContactEmailAddressesKey) {
            chosen = contact.emailAddresses.first.map { $0.value as String }
        }
        let tidied = EmailAddressCheck.tidied(chosen ?? "")
        guard !tidied.isEmpty else { return nil }
        var name = ""
        if contact.areKeysAvailable([CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]) {
            name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
        }
        return EmailPerson(name: name, address: tidied)
    }
}

/// Presents Apple's screen from an empty view controller behind the button that asked, so that it opens
/// in that window and, on an iPad, the share sheet's popover points at the button. The picker needs no
/// access to contacts: it runs outside the app, and the app gets only what was chosen.
struct SystemSheet: UIViewControllerRepresentable {
    let request: SystemRequest?
    var onPick: (EmailPerson) -> Void = { _ in }
    var onOutcome: (EmailOutcome) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ anchor: UIViewController, context: Context) {
        context.coordinator.onPick = onPick
        context.coordinator.onOutcome = onOutcome
        context.coordinator.show(request, from: anchor)
    }

    static func dismantleUIViewController(_ anchor: UIViewController, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate, CNContactPickerDelegate {
        var onPick: (EmailPerson) -> Void = { _ in }
        var onOutcome: (EmailOutcome) -> Void = { _ in }
        private weak var shown: UIViewController?
        /// The folder of the share this anchor opened, until it is removed.
        private var folder: URL?

        func show(_ request: SystemRequest?, from anchor: UIViewController) {
            guard let request, !request.taken else { return }
            request.taken = true
            // Not while SwiftUI is updating its views.
            Task { @MainActor [weak self, weak anchor] in
                guard let self, let anchor, anchor.presentedViewController == nil else {
                    ShareFolder.remove(request.folder)
                    return
                }
                // Nothing is presented here any more, so an earlier share's files are finished with.
                ShareFolder.remove(self.folder)
                self.folder = request.folder
                guard let controller = self.controller(for: request.kind, anchor: anchor) else { return }
                self.shown = controller
                anchor.present(controller, animated: true)
            }
        }

        /// The view that asked is going away.
        func close() {
            if let shown, shown.presentingViewController != nil, !shown.isBeingDismissed {
                shown.dismiss(animated: false)
            }
            shown = nil
            ShareFolder.remove(folder)
            folder = nil
        }

        private func controller(for kind: SystemRequest.Kind, anchor: UIViewController) -> UIViewController? {
            switch kind {
            case .contacts:
                let picker = CNContactPickerViewController()
                picker.delegate = self
                picker.displayedPropertyKeys = [CNContactEmailAddressesKey]
                picker.predicateForEnablingContact = NSPredicate(format: "emailAddresses.@count > 0")
                picker.predicateForSelectionOfContact = NSPredicate(format: "emailAddresses.@count == 1")
                picker.predicateForSelectionOfProperty = NSPredicate(format: "key == 'emailAddresses'")
                return picker
            case .mail(let draft):
                guard MFMailComposeViewController.canSendMail() else {
                    onOutcome(.failed)
                    return nil
                }
                let mail = MFMailComposeViewController()
                mail.mailComposeDelegate = self
                // With no address the person fills in To in the draft.
                if !draft.to.isEmpty { mail.setToRecipients([draft.to]) }
                mail.setSubject(draft.subject)
                mail.setMessageBody(draft.html, isHTML: true)
                for file in draft.files {
                    mail.addAttachmentData(file.data, mimeType: file.type, fileName: file.name)
                }
                return mail
            case .share(let draft):
                var items: [Any] = [draft.text]
                items.append(contentsOf: draft.files)
                let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
                let folder = draft.folder
                activity.completionWithItemsHandler = { [weak self] type, completed, _, error in
                    // Called too when the person backs out of the chosen app and the sheet stays open.
                    guard let end = EmailShareEnd.outcome(completed: completed, choseAnApp: type != nil,
                                                          failed: error != nil) else { return }
                    MainActor.assumeIsolated {
                        ShareFolder.remove(folder)
                        self?.onOutcome(end)
                    }
                }
                activity.popoverPresentationController?.sourceView = anchor.view
                activity.popoverPresentationController?.sourceRect = anchor.view.bounds
                return activity
            }
        }

        // The delegates below are called on the main thread; their protocols may not say so.

        nonisolated func mailComposeController(_ controller: MFMailComposeViewController,
                                               didFinishWith result: MFMailComposeResult, error: (any Error)?) {
            let outcome: EmailOutcome
            switch result {
            case .sent: outcome = .sent
            case .saved: outcome = .saved
            case .cancelled: outcome = .cancelled
            case .failed: outcome = .failed
            @unknown default: outcome = .failed
            }
            MainActor.assumeIsolated {
                self.shown?.dismiss(animated: true)
                self.shown = nil
                self.onOutcome(outcome)
            }
        }

        /// A contact with one address. The picker closes itself.
        nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            guard let person = PickedContact.person(contact, address: nil) else { return }
            MainActor.assumeIsolated { self.onPick(person) }
        }

        /// One address of a contact with several.
        nonisolated func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
            guard contactProperty.key == CNContactEmailAddressesKey, let address = contactProperty.value as? String,
                  let person = PickedContact.person(contactProperty.contact, address: address) else { return }
            MainActor.assumeIsolated { self.onPick(person) }
        }
    }
}
