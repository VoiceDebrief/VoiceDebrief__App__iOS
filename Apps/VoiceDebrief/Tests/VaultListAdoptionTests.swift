import Foundation
import Testing
import SGitVault
@testable import VoiceDebrief

/// A Keychain that refuses writes to some names, as a device locked since it started, or a full
/// Keychain, refuses them. Reads and everything else go to an ordinary store in memory.
final class RefusingStore: SecretStore, @unchecked Sendable {
    let inner = MemoryStore()
    /// Names starting with any of these are refused.
    var refused: [String] = []

    func get(_ name: String, _ home: SecretHome) -> Data? { inner.get(name, home) }

    @discardableResult
    func set(_ name: String, _ value: Data?, _ home: SecretHome) -> Bool {
        if refused.contains(where: { name.hasPrefix($0) }) { return false }
        return inner.set(name, value, home)
    }

    func names(_ home: SecretHome) -> [String] { inner.names(home) }
}

/// Review fixes, 18 December 2026: the lists earlier builds kept are removed only once every vault,
/// server and token in them reads back from an item of its own, and a list that cannot be read is kept.
@Suite("Vault lists from earlier builds")
@MainActor
struct VaultListAdoptionTests {
    private static func book(_ store: any SecretStore) -> VaultBook {
        VaultBook(store: store, localRoot: Device.folder("adopt-local"), cacheRoot: Device.folder("adopt-cache"))
    }

    @Test func theOldListStaysUntilEveryVaultReadsBack() throws {
        let store = RefusingStore()
        let vault = SavedVault(id: "aaaa1111", name: "Here", keyText: VaultCreate.newKeyText(),
                               addedAt: Date(timeIntervalSince1970: 1_000), createdHere: true, onDevice: true)
        store.set("vaults", try JSONEncoder().encode([vault]))

        // The Keychain refuses the vault's own item: the list is the only copy of its key, so it stays.
        store.refused = [VaultBook.vaultPrefix]
        _ = Self.book(store)
        #expect(store.get("vaults") != nil)

        // The next launch can write it: the vault is adopted and the list goes.
        store.refused = []
        let book = Self.book(store)
        #expect(book.vaults == [vault])
        #expect(store.get("vaults") == nil)
    }

    @Test func anUnreadableListIsKeptAsideNotDeleted() {
        let store = MemoryStore()
        store.set("vaults", Data("not a list".utf8))
        let book = Self.book(store)
        #expect(book.vaults.isEmpty)
        #expect(store.get("vaults") == nil)
        #expect(store.get("vaults-unreadable") == Data("not a list".utf8))

        // A second one that cannot be read does not take the first one's place.
        store.set("vaults", Data("another".utf8))
        _ = Self.book(store)
        #expect(store.get("vaults-unreadable") == Data("not a list".utf8))
        #expect(store.get("vaults-unreadable-2") == Data("another".utf8))
        // Neither is one of the kinds iCloud Keychain carries.
        let shared = SharedSecrets(store: store, prefixes: [VaultBook.vaultPrefix, VaultBook.serverPrefix, VaultBook.tokenPrefix]).names("")
        #expect(!shared.contains("vaults-unreadable"))
        #expect(!shared.contains("vaults-unreadable-2"))
    }

    @Test func aSecondTryDoesNotPutBackWhatChangedSince() throws {
        let store = MemoryStore()
        let old = SavedVault(id: "aaaa1111", name: "Here", keyText: VaultCreate.newKeyText(),
                             addedAt: Date(timeIntervalSince1970: 1_000), createdHere: true, onDevice: true, localHead: "one")
        store.set("vaults", try JSONEncoder().encode([old]))
        // What a first try that could not finish left behind, changed since: renamed, with a newer head.
        var newer = old
        newer.name = "Renamed"
        newer.localHead = "two"
        store.set(VaultBook.vaultPrefix + old.id, try JSONEncoder().encode(newer.shared))
        store.set(VaultBook.stateName, try JSONEncoder().encode([old.id: newer.local]))

        let book = Self.book(store)
        #expect(book.vaults == [newer])
        #expect(store.get("vaults") == nil)
    }

    @Test func aSecondTryDoesNotMakeASecondServer() throws {
        let store = RefusingStore()
        let orphan = SavedVault(id: "bbbb2222", name: "There", keyText: VaultCreate.newKeyText(),
                                addedAt: Date(timeIntervalSince1970: 2_000), createdHere: false)
        store.set("vaults", try JSONEncoder().encode([orphan]))
        store.set("access-token", Data("old-token".utf8))

        // The token cannot be written: the old token and list stay.
        store.refused = [VaultBook.tokenPrefix]
        _ = Self.book(store)
        #expect(store.get("access-token") == Data("old-token".utf8))
        #expect(store.get("vaults") != nil)

        store.refused = []
        let book = Self.book(store)
        let remote = try #require(book.remotes.first)
        #expect(book.remotes.count == 1)
        #expect(remote.url == VaultAddress.defaultServer)
        #expect(book.hasToken(remote))
        #expect(store.get(VaultBook.tokenName(remote.id)) == Data("old-token".utf8))
        #expect(book.vaults.first?.remoteId == remote.id)
        #expect(store.get("access-token") == nil)
        #expect(store.get("vaults") == nil)
    }
}
