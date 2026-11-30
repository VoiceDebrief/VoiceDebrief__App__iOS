import Foundation
import Security
import Testing
@testable import SGit

/// The real Keychain of the simulator, under a service of the test's own, removed afterwards: the default store
/// still writes what it wrote before `whenUnlocked` existed (so vault keys are untouched), and the sign-in store
/// writes this device only, readable only while unlocked.
@Suite("Keychain homes", .serialized)
struct KeychainHomeTests {
    static func accessibility(service: String, name: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: name,
                                    kSecAttrSynchronizable as String: false,
                                    kSecReturnAttributes as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let attributes = out as? [String: Any] else { return nil }
        return attributes[kSecAttrAccessible as String] as? String
    }

    @Test func theDefaultStoreStillWritesAfterFirstUnlockThisDeviceOnly() throws {
        let service = "ai.sgit.vaults.app.tests.\(UUID().uuidString)"
        let store = KeychainStore(service: service)
        defer { store.set("k", nil, .thisDeviceOnly) }
        #expect(store.set("k", Data("v".utf8), .thisDeviceOnly))
        #expect(Self.accessibility(service: service, name: "k") == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    @Test func theSignInStoreWritesWhenUnlockedThisDeviceOnly() throws {
        let service = "ai.sgit.vaults.app.tests.\(UUID().uuidString)"
        let store = KeychainStore(service: service, whenUnlocked: true)
        defer { store.set("k", nil, .thisDeviceOnly) }
        #expect(store.set("k", Data("v".utf8), .thisDeviceOnly))
        #expect(store.get("k", .thisDeviceOnly) == Data("v".utf8))
        #expect(Self.accessibility(service: service, name: "k") == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }
}
