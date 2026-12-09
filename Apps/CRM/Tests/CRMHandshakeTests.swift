import Foundation
import SGitPeople
import Testing
@testable import CRM

/// The QR handshake (CRMHandshake): made-up keys and a made-up vault key only. By cl-2.crm.ios@dinis, 9 Dec 2026.
struct CRMHandshakeTests {
    /// Built from parts, so no leak scan mistakes this made-up key for a real one.
    static let madeUpKey = ["sgit", "private", "vault", ["abcdefghijklmnop0123456789", "abcd1234"].joined(separator: ":")].joined(separator: "_")

    /// The text seal-for.mjs writes: a line about who it is for, then the key on its own line.
    static func sealForText(_ key: String) -> String {
        "For Example Person: the vault \"Example CRM (made up)\". This browser key (sha256:0000000000000000, \"x\") is recognised as Example Person's by an agent, 2026-12-09T09:00:00Z.\n\(key)\n"
    }

    @Test func findsTheVaultKeyLine() {
        #expect(CRMHandshake.vaultKey(in: Self.sealForText(Self.madeUpKey)) == Self.madeUpKey)
        let read = ["sgit", "private", "read", String(repeating: "a1", count: 32) + ":abcd1234"].joined(separator: "_")
        #expect(CRMHandshake.vaultKey(in: "hello\n\(read)") == read)
        #expect(CRMHandshake.vaultKey(in: "no key here\n" + ["sgit", "private", "vault", "TOOSHORT:x"].joined(separator: "_")) == nil)
    }

    /// A fixed day before every pin's end, so CI does not turn red when a pin ends (security N-2).
    static let beforeTheEnd = ISO8601DateFormatter().date(from: "2026-12-10T00:00:00Z")!

    @Test func theTeamKeysAreThePinnedOnes() {
        let bundles = CRMTeamKeys.bundles(now: Self.beforeTheEnd)
        #expect(bundles.count == CRMTeamKeys.pinned.count)
        #expect(bundles.map(\.signingFingerprint) == CRMTeamKeys.pinned.map(\.signingFingerprint))
    }

    @Test func theKeyQRIsPkiSgitAisShape() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let text = try CRMHandshake.keyQRText(me.bundle)
        #expect(text.hasPrefix(#"{"v":1,"kind":"pki.sgit.ai/qr/key/v1","fp":""#))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["v", "kind", "fp", "label", "code"])
        #expect(object["fp"] as? String == me.bundle.signingFingerprint)
        let code = try #require(object["code"] as? String)
        let back = try #require(PKI.parseKeyCode(code))
        #expect(back.signingFingerprint == me.bundle.signingFingerprint)
    }

    @Test func aSealedKeyFromATeamKeyOpens() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        var message = PeopleMessage(kind: .text, from: agent.bundle.signingFingerprint, to: me.bundle.signingFingerprint,
                                    text: Self.sealForText(Self.madeUpKey), expires: Date().addingTimeInterval(7 * 86_400))
        message.grant = AccessGrant(endpoint: "https://dev.send.sgraph.ai", token: "made-up-token", name: "CRM")
        let code = try message.sealedText(to: me.bundle, from: agent)
        let qr = #"{"v":1,"kind":"pki.sgit.ai/qr/sealed/v1","to":""# + me.bundle.signingFingerprint + #"","code":""# + code + #""}"#
        let got = try CRMHandshake.open(qr, me: me, team: [agent.bundle])
        #expect(got.vaultKey == Self.madeUpKey)
        #expect(got.token == "made-up-token")
        #expect(got.from == agent.bundle.signingFingerprint)
    }

    @Test func aSealedKeyFromAnyoneElseIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let stranger = try PKI.generate(label: "stranger (made up)")
        let message = PeopleMessage(kind: .text, from: stranger.bundle.signingFingerprint, to: me.bundle.signingFingerprint,
                                    text: Self.sealForText(Self.madeUpKey))
        let code = try message.sealedText(to: me.bundle, from: stranger)
        #expect(throws: CRMHandshake.Failure.notFromTheTeam) { try CRMHandshake.open(code, me: me, team: CRMTeamKeys.bundles(now: Self.beforeTheEnd)) }
        #expect(throws: CRMHandshake.Failure.notSealed) { try CRMHandshake.open("not a code", me: me, team: []) }
    }

    @Test func theIdentityIsMadeOnceAndKept() throws {
        let handshake = CRMHandshake(store: MemoryStore())
        #expect(!handshake.hasIdentity)
        let first = try handshake.identity(label: "Example iPhone (made up)")
        let again = try handshake.identity(label: "another label")
        #expect(first.bundle.signingFingerprint == again.bundle.signingFingerprint)
    }

    @Test func aSealedKeyWithoutAnEndIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let message = PeopleMessage(kind: .text, from: agent.bundle.signingFingerprint, to: me.bundle.signingFingerprint,
                                    text: Self.sealForText(Self.madeUpKey))
        let code = try message.sealedText(to: me.bundle, from: agent)
        #expect(throws: CRMHandshake.Failure.expired) { try CRMHandshake.open(code, me: me, team: [agent.bundle]) }
    }

    @Test func aSealedKeyForAnotherDeviceIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let other = try PKI.generate(label: "Another iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let message = PeopleMessage(kind: .text, from: agent.bundle.signingFingerprint, to: other.bundle.signingFingerprint,
                                    text: Self.sealForText(Self.madeUpKey), expires: Date().addingTimeInterval(86_400))
        let code = try message.sealedText(to: other.bundle, from: agent)
        #expect(throws: CRMHandshake.Failure.notSealed) { try CRMHandshake.open(code, me: me, team: [agent.bundle]) }
    }

    @Test func pinsAreCheckedByComputedFingerprintAndEnd() throws {
        let bundle = try #require(CRMTeamKeys.bundles(now: Self.beforeTheEnd).first)
        #expect(CRMTeamKeys.fingerprint(pem: bundle.sign) == bundle.signingFingerprint)
        #expect(CRMTeamKeys.fingerprint(pem: bundle.encrypt) == bundle.fingerprint)
        let later = try #require(ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"))
        #expect(CRMTeamKeys.bundles(now: later).isEmpty)
        let stranger = try PKI.generate(label: "stranger (made up)")
        #expect(CRMTeamKeys.fingerprint(pem: stranger.bundle.sign) != bundle.signingFingerprint)
    }

    /// Fails on purpose once a pin has ended: the message says what to do.
    @Test func noPinnedCRMAgentKeyHasEnded() {
        #expect(CRMTeamKeys.bundles().count == CRMTeamKeys.pinned.count, "A pinned CRM agent key has passed its end date: pin the agent's new key")
    }

    // A forged sender (from = a team key, signed by a stranger) cannot be built through SGitPeople's public API
    // (signedJSON is internal, and seal(to:from:) refuses a from that is not the signer); it belongs in SGitPeople's own tests.

    @Test func aSentAtInTheFutureIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let later = Date().addingTimeInterval(30 * 86_400)
        let message = PeopleMessage(kind: .text, from: agent.bundle.signingFingerprint, to: me.bundle.signingFingerprint,
                                    sentAt: later, text: Self.sealForText(Self.madeUpKey), expires: later.addingTimeInterval(86_400))
        let code = try message.sealedText(to: me.bundle, from: agent)
        #expect(throws: CRMHandshake.Failure.expired) { try CRMHandshake.open(code, me: me, team: [agent.bundle]) }
    }

    @Test func aVaultOutsideAPinsScopeIsRefused() {
        #expect(!CRMTeamKeys.allows("sha256:0000000000000000", vaultID: "abcd1234"))
        #expect(CRMTeamKeys.allows("sha256:c312eee882a608ff", vaultID: "lw6wfak9"))
        #expect(!CRMTeamKeys.allows("sha256:c312eee882a608ff", vaultID: "abcd1234"))
    }
}
