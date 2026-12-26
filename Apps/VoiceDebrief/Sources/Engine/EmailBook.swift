import Foundation
import Observation

/// One email address the person chose to keep: for a contact of the app (`contact` is that contact's lane
/// link) or on its own. It is kept apart from `Recipient` on purpose: the QR code and the link that are
/// shared never carry it, and nothing the app sends encrypted ever uses it.
struct EmailEntry: Codable, Equatable, Sendable, Identifiable {
    var name: String
    var address: String
    var contact: String? = nil

    var id: String { contact ?? "address:" + address.lowercased() }
}

/// An entry as it is offered: a contact goes by the name it has now.
struct KeptAddress: Equatable, Sendable, Identifiable {
    var entry: EmailEntry
    var name: String
    var id: String { entry.id }
    var person: EmailPerson { EmailPerson(name: name, address: entry.address) }
}

enum KeptAddresses {
    /// Contacts with an address first, in the contacts' order, then the addresses kept on their own. An
    /// address whose contact is not on this device is not offered.
    static func offered(_ entries: [EmailEntry], contacts: [Recipient]) -> [KeptAddress] {
        let withContact = contacts.compactMap { contact in
            entries.first { $0.contact == contact.link }.map { KeptAddress(entry: $0, name: contact.name) }
        }
        return withContact + entries.filter { $0.contact == nil }.map { KeptAddress(entry: $0, name: $0.name) }
    }

    /// The kept entry that already holds this address, if any.
    static func holding(_ address: String, in offered: [KeptAddress]) -> KeptAddress? {
        offered.first { $0.entry.address.lowercased() == address.lowercased() }
    }

    /// The one contact of this name with no address yet. Two of the same name: none, so as not to guess.
    static func contact(named name: String, contacts: [Recipient], entries: [EmailEntry]) -> Recipient? {
        func plain(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let wanted = plain(name)
        guard !wanted.isEmpty else { return nil }
        let same = contacts.filter { plain($0.name) == wanted }
        guard same.count == 1, let found = same.first, !entries.contains(where: { $0.contact == found.link }) else { return nil }
        return found
    }
}

/// The addresses kept on this device, in one JSON file of their own. They go into no vault, note or log.
@MainActor
@Observable
final class EmailBook {
    static let shared: EmailBook = {
        if let file = LaunchOptions.sampleFile("email-addresses.json") { return EmailBook(file: file) }
        return EmailBook()
    }()

    let file: URL
    private(set) var entries: [EmailEntry] = []

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "email-addresses.json")
    }

    init(file: URL = EmailBook.defaultFile) {
        self.file = file
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([EmailEntry].self, from: data) {
            entries = saved
        }
    }

    func address(forContact link: String) -> String? {
        entries.first { $0.contact == link }?.address
    }

    /// Keeps an address for a contact (replacing the one it had) or on its own (replacing the same address).
    func keep(_ person: EmailPerson, contact link: String? = nil) {
        let entry = EmailEntry(name: person.name, address: EmailAddressCheck.tidied(person.address), contact: link)
        guard !entry.address.isEmpty else { return }
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        write()
    }

    func remove(_ entry: EmailEntry) {
        entries.removeAll { $0.id == entry.id }
        write()
    }

    /// The contact was removed: its address goes with it.
    func removeContact(_ link: String) {
        guard entries.contains(where: { $0.contact == link }) else { return }
        entries.removeAll { $0.contact == link }
        write()
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(entries).write(to: file, options: .atomic)
    }
}
