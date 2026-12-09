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
        let got = try CRMHandshake.open(qr, me: me, team: [agent.bundle], allows: Self.anyVault)
        #expect(got.vaultKey == Self.madeUpKey)
        #expect(got.vaultID == "abcd1234")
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
        #expect(!CRMTeamKeys.allows("sha256:0000000000000000", "abcd1234"))
        #expect(CRMTeamKeys.allows("sha256:c312eee882a608ff", "lw6wfak9"))
        #expect(!CRMTeamKeys.allows("sha256:c312eee882a608ff", "abcd1234"))
    }

    // MARK: Added in review by cl-1.ios.crm@dinis (9 Dec 2026): a fresh pair of eyes on patches 0001-0004.

    /// For tests whose made-up agent key is not pinned: the scope is tested on its own below.
    static let anyVault: (String, String) -> Bool = { _, _ in true }

    /// A sealed code as message.js would make it, with `expires` and `at` written as given (inside the signature).
    static func code(to me: PKIIdentity, from agent: PKIIdentity, text: String = sealForText(madeUpKey),
                     at: String? = nil, expires: String?, token: String? = nil) throws -> String {
        var message = PeopleMessage(kind: .text, from: agent.bundle.signingFingerprint, to: me.bundle.signingFingerprint, text: text)
        if let at { message.sentAt = at }
        message.expires = expires
        if let token { message.grant = AccessGrant(endpoint: "https://dev.send.sgraph.ai", token: token, name: "CRM") }
        return try message.sealedText(to: me.bundle, from: agent)
    }

    static func iso(_ date: Date, fractional: Bool = false) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f.string(from: date)
    }

    /// The bug the review found: seal-for.mjs passes `new Date(...).toISOString()` as `expires`, so it carries
    /// milliseconds; it was read as no end at all, and every real code was refused as expired.
    @Test func aCodeWithMillisecondsAsMessageJSWritesItOpens() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let expires = Self.iso(Date().addingTimeInterval(7 * 86_400 - 60), fractional: true)
        #expect(expires.contains("."))
        let code = try Self.code(to: me, from: agent, expires: expires)
        let got = try CRMHandshake.open(code, me: me, team: [agent.bundle], allows: Self.anyVault)
        #expect(got.vaultKey == Self.madeUpKey)
    }

    @Test func timesAreReadWithAndWithoutFractions() throws {
        let whole = try #require(CRMHandshake.date("2026-12-16T10:02:31Z"))
        let fractional = try #require(CRMHandshake.date("2026-12-16T10:02:31.456Z"))
        #expect(abs(fractional.timeIntervalSince(whole) - 0.456) < 0.001)
        #expect(CRMHandshake.date("16 December 2026") == nil)
        #expect(CRMHandshake.date("") == nil)
    }

    @Test func aCodeThatLivesLongerThanAWeekIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let code = try Self.code(to: me, from: agent, expires: Self.iso(Date().addingTimeInterval(8 * 86_400)))
        #expect(throws: CRMHandshake.Failure.expired) { try CRMHandshake.open(code, me: me, team: [agent.bundle], allows: Self.anyVault) }
    }

    @Test func aCodeThatHasEndedIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let now = Date()
        let code = try Self.code(to: me, from: agent, at: Self.iso(now.addingTimeInterval(-2 * 86_400)),
                                 expires: Self.iso(now.addingTimeInterval(-86_400), fractional: true))
        #expect(throws: CRMHandshake.Failure.expired) { try CRMHandshake.open(code, me: me, team: [agent.bundle], now: now, allows: Self.anyVault) }
    }

    @Test func aCodeWithAnUnreadableEndIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let code = try Self.code(to: me, from: agent, expires: "next Tuesday")
        #expect(throws: CRMHandshake.Failure.expired) { try CRMHandshake.open(code, me: me, team: [agent.bundle], allows: Self.anyVault) }
    }

    @Test func aCodeWithNoVaultKeyIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let code = try Self.code(to: me, from: agent, text: "Hello, no key in here.\n", expires: Self.iso(Date().addingTimeInterval(86_400)))
        #expect(throws: CRMHandshake.Failure.noVaultKey) { try CRMHandshake.open(code, me: me, team: [agent.bundle], allows: Self.anyVault) }
    }

    @Test func anEmptyTokenIsNoToken() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let code = try Self.code(to: me, from: agent, expires: Self.iso(Date().addingTimeInterval(86_400)), token: "")
        #expect(try CRMHandshake.open(code, me: me, team: [agent.bundle], allows: Self.anyVault).token == nil)
    }

    /// The scope is now checked by CRMHandshake.open itself, with its own message, not only by TeamVault.
    @Test func aTeamKeyHandingOverAVaultOutsideItsScopeIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let code = try Self.code(to: me, from: agent, expires: Self.iso(Date().addingTimeInterval(86_400)))
        #expect(throws: CRMHandshake.Failure.vaultNotAllowed("abcd1234")) { try CRMHandshake.open(code, me: me, team: [agent.bundle]) }
        let onlyOther: (String, String) -> Bool = { _, vault in vault == "lw6wfak9" }
        #expect(throws: CRMHandshake.Failure.vaultNotAllowed("abcd1234")) { try CRMHandshake.open(code, me: me, team: [agent.bundle], allows: onlyOther) }
    }

    @Test func theLinkFormOpensAndOverlongTextIsRefused() throws {
        let me = try PKI.generate(label: "Example iPhone (made up)")
        let agent = try PKI.generate(label: "example-crm-agent (made up)")
        let code = try Self.code(to: me, from: agent, expires: Self.iso(Date().addingTimeInterval(86_400)))
        #expect(try CRMHandshake.open(SealedText.link(code), me: me, team: [agent.bundle], allows: Self.anyVault).vaultKey == Self.madeUpKey)
        let long = code + String(repeating: " ", count: CRMHandshake.maxText)
        #expect(throws: CRMHandshake.Failure.notSealed) { try CRMHandshake.open(long, me: me, team: [agent.bundle], allows: Self.anyVault) }
    }

    @Test func anUnreadableIdentityIsNeverReplaced() throws {
        let store = MemoryStore()
        store.set(CRMHandshake.identityName, Data("not an identity".utf8))
        let handshake = CRMHandshake(store: store)
        #expect(throws: CRMHandshake.IdentityProblem.unreadable) { try handshake.identity(label: "Example iPhone (made up)") }
        #expect(store.get(CRMHandshake.identityName) == Data("not an identity".utf8))
    }

    /// A Keychain that takes nothing, as one can when the device is locked.
    final class RefusingStore: SecretStore, @unchecked Sendable {
        func get(_ name: String, _ home: SecretHome) -> Data? { nil }
        func set(_ name: String, _ value: Data?, _ home: SecretHome) -> Bool { false }
        func names(_ home: SecretHome) -> [String] { [] }
    }

    @Test func anIdentityThatCannotBeKeptIsNotHandedOut() throws {
        let handshake = CRMHandshake(store: RefusingStore())
        #expect(throws: CRMHandshake.IdentityProblem.notKept) { try handshake.identity(label: "Example iPhone (made up)") }
    }
}
