import Foundation
import Security
import Testing
@testable import SGit

/// What each Keychain store writes. Checked as the value `KeychainStore` puts on the item, not by a round trip:
/// the CI build is unsigned, so the simulator's Keychain refuses it (no entitlement).
@Suite("Keychain homes")
struct KeychainHomeTests {
    @Test func theDefaultStoreStillWritesAfterFirstUnlockThisDeviceOnly() {
        let store = KeychainStore()
        #expect(!store.whenUnlocked)
        #expect(KeychainStore.accessibility(.thisDeviceOnly, whenUnlocked: store.whenUnlocked)
                == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        #expect(KeychainStore.accessibility(.synchronised, whenUnlocked: store.whenUnlocked)
                == kSecAttrAccessibleAfterFirstUnlock)
    }

    @Test func theSignInStoreWritesWhenUnlockedThisDeviceOnly() {
        let store = KeychainStore(service: "ai.sgit.vaults.app.signins", whenUnlocked: true)
        #expect(KeychainStore.accessibility(.thisDeviceOnly, whenUnlocked: store.whenUnlocked)
                == kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }
}
