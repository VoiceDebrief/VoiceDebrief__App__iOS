import CryptoKit
import Foundation
import SGitPeople

/// The QR handshake that gives this device a CRM vault (Dinis Cruz, 9 Dec 2026, in cl-2.crm.ios's session: "the first
/// thing that we need to do is the whole handshake, where I need to basically get the key from the mobile app, which I
/// then give to the agent, so he can give me the Vault key, and this should be all use QR codes").
///
/// 1. This device makes its own pki.sgit.ai identity (an encryption half and a signing half), kept in the Keychain.
/// 2. It shows its public key as pki.sgit.ai's key QR (`pki.sgit.ai/qr/key/v1`, a k1 code), as the web CRM's You page does.
/// 3. The person gives that QR to the CRM's agent, which runs Site__Tool__CRM `crm/tools/seal-for.mjs`: the vault key
///    (and the SG/Send token as a grant) sealed to this device's key and signed by the agent's key.
/// 4. The person scans or pastes the sealed QR (`pki.sgit.ai/qr/sealed/v1`, an m1 code) here. It is opened only if it is
///    sealed to this device, signed by a key pinned in `CRMTeamKeys`, and not expired.
///
/// The signing-only device key in TeamVault (crm/device-key/v1) stays as it is, for commits and the person's record.
/// By cl-2.crm.ios@dinis, 9 Dec 2026; reviewed and hardened by cl-1.ios.crm@dinis the same day. Apache-2.0.
struct CRMHandshake: Sendable {
    static let identityName = "crm.handshake.identity"
    static let keyKind = "pki.sgit.ai/qr/key/v1"

    let store: any SecretStore

    init(store: any SecretStore = KeychainStore()) { self.store = store }

    enum IdentityProblem: Error, Equatable, LocalizedError {
        case unreadable, notKept

        var errorDescription: String? {
            switch self {
            case .unreadable: "This device's CRM key is in the Keychain but cannot be read. It was left as it is, not replaced."
            case .notKept: "This device's CRM key could not be kept in the Keychain, so it was not made."
            }
        }
    }

    /// This device's identity, made on first use (RSA-4096 and P-256, as pki.sgit.ai makes them). Never leaves the Keychain.
    /// Slow the first time (an RSA-4096 key): call it off the main actor. A saved identity that cannot be read is never
    /// overwritten (an agent may already have sealed a vault key to it); one that cannot be kept is not handed out, or the
    /// QR shown would change on every visit.
    func identity(label: String) throws -> PKIIdentity {
        if let data = store.get(Self.identityName) {
            guard let saved = try? JSONDecoder().decode(PKIIdentity.self, from: data) else { throw IdentityProblem.unreadable }
            return saved
        }
        let made = try PKI.generate(label: label)
        guard store.set(Self.identityName, try JSONEncoder().encode(made), .thisDeviceOnly) else { throw IdentityProblem.notKept }
        return made
    }

    var hasIdentity: Bool { store.get(Self.identityName) != nil }

    /// The key QR's text: `{"v":1,"kind":"pki.sgit.ai/qr/key/v1","fp","label","code"}`, in pki.sgit.ai's own key order
    /// (message.js qrKey), so the agent's `parseQrText` takes it. Public: safe to show.
    static func keyQRText(_ bundle: PKIBundle) throws -> String {
        let label = String(bundle.label.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f }.prefix(80))
        let object: OrderedJSON = .object([("v", .number("1")), ("kind", .string(keyKind)),
                                           ("fp", .string(bundle.signingFingerprint)), ("label", .string(label)),
                                           ("code", .string(try PKI.keyCode(bundle)))])
        return TeamVault.compact(object)
    }

    struct Received: Equatable {
        /// The vault key or read key, as TeamVault.open(keyText:) takes it.
        var vaultKey: String
        /// The SG/Send access token, when the agent sealed one with it.
        var token: String?
        /// The signing fingerprint of the agent that sealed it, one of the pinned team keys.
        var from: String
        /// The vault id, the part of the key after its last colon.
        var vaultID: String { String(vaultKey.split(separator: ":").last ?? "") }
    }

    enum Failure: Error, Equatable, LocalizedError {
        case notSealed, notFromTheTeam, expired, noVaultKey, vaultNotAllowed(String), anotherVaultIsOpen(String)

        var errorDescription: String? {
            switch self {
            case .notSealed: "This is not a sealed CRM code for this device."
            case .notFromTheTeam: "It was not signed by one of the CRM's agents, so it was not opened."
            case .expired: "This code has expired, or carries no end date: ask the agent for a new one."
            case .noVaultKey: "It opened, but holds no vault key."
            case .vaultNotAllowed(let id): "It was signed by one of the CRM's agents, but that agent may not hand over vault \(id), so it was not opened."
            case .anotherVaultIsOpen(let id): "Vault \(id) is open here: close it first, or confirm you want to replace it."
            }
        }
    }

    /// The longest text taken: a sealed QR is at most pki.sgit.ai's 2,300 characters plus its JSON wrapping.
    static let maxText = 3000
    /// The longest a code may live, from when it was sealed to its end (seal-for.mjs gives 7 days), plus clock slack.
    static let maxLife: TimeInterval = 7 * 86_400 + 600
    /// How far ahead of this device's clock a code's time of sealing may be.
    static let clockSlack: TimeInterval = 600

    /// Opens a sealed QR's text (the JSON object, a bare m1 code or a pki.sgit.ai link) with `me`, trusting only `team`,
    /// and only for a vault `allows` lets the signer hand over (the pinned scopes by default).
    static func open(_ text: String, me: PKIIdentity, team: [PKIBundle], now: Date = Date(),
                     allows: (_ signer: String, _ vaultID: String) -> Bool = CRMTeamKeys.allows) throws -> Received {
        guard text.count <= maxText, let envelope = SealedText.envelope(in: text) else { throw Failure.notSealed }
        let opened: OpenedMessage
        do { opened = try PeopleMessage.open(envelope: envelope, me: me, contacts: team, now: now) } catch { throw Failure.notSealed }
        guard opened.trust == .contact, let from = opened.signer else { throw Failure.notFromTheTeam }
        // Our own reading of both times, not `opened.expired`: SGitPeople treats an end it cannot read as no end.
        guard let expires = opened.message.expires.flatMap(date), let sent = date(opened.message.sentAt),
              now <= expires, sent <= now.addingTimeInterval(clockSlack), sent <= expires,
              expires.timeIntervalSince(sent) <= maxLife else { throw Failure.expired }
        guard let key = vaultKey(in: opened.message.text) else { throw Failure.noVaultKey }
        let token = opened.message.grant.map(\.token).flatMap { $0.isEmpty ? nil : $0 }
        let received = Received(vaultKey: key, token: token, from: from)
        guard allows(from, received.vaultID) else { throw Failure.vaultNotAllowed(received.vaultID) }
        return received
    }

    /// An ISO 8601 time with or without fractional seconds. pki.sgit.ai's message.js writes `expires` with
    /// `toISOString()` ("2026-12-16T10:02:31.456Z"); ContactCard.date reads only whole seconds, so every real code
    /// from seal-for.mjs would have been refused as expired.
    static func date(_ text: String) -> Date? {
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        if let d = whole.date(from: text) { return d }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    /// The first line of `text` that is a vault key or a read key. seal-for.mjs puts the key on a line of its own.
    static func vaultKey(in text: String) -> String? {
        let full = /^(sgit_private_vault_)?[a-z0-9]{16,64}:[a-z0-9]{4,32}$/
        let read = /^(sgit_private_read_|sgit_rk1_|sgit_public_read_)[0-9a-f]{64}:[a-z0-9]{4,32}$/
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.wholeMatch(of: full) != nil || line.wholeMatch(of: read) != nil { return line }
        }
        return nil
    }
}

/// The CRM agents' public keys this app trusts to hand it a vault key, pinned from Site__Tool__CRM `crm/team/keys/`
/// (dev d6e0660): public halves only, each checked against its signing fingerprint. A key is added here by a reviewed
/// commit, never at run time.
enum CRMTeamKeys {
    /// Each pin ends (security S-1): a session key stops at its agent's next recycle; not_after matches the website's
    /// trusted-list entry. Changing pins without a build is a question for the CRM's keeper.
    static let pinned: [(agent: String, signingFingerprint: String, notAfter: Date, vaults: Set<String>?, json: String)] = [
        // Site__Agent__CRM site/keys/cl-8.crm.blackhat-eu.json (key commit 639f17d, signed by that key): the Black Hat
        // CRM agent on the cl-8 account, where Dinis moved the CRM work on 10 Dec. It replaces cl-2.crm.blackhat-eu's gen 3
        // key (sha256:c312eee882a608ff), retired with its session. End moved to 31 January 2027 on Dinis's word (15 Dec).
        ("cl-8.crm.blackhat-eu@dinis", "sha256:90fe930d969da135", ISO8601DateFormatter().date(from: "2027-01-31T23:59:59Z")!,
         ["lw6wfak9"], // the only vault it may hand over (cl-2.crm.conductor gen 9, 09:35 UTC 9 Dec); more only with Dinis's yes
         #"{"v":1,"encrypt":"-----BEGIN PUBLIC KEY-----\nMIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEA0/Qp76LlM9YULXtkc+dX\nXdcuea8YvnAR4zcXfsWgXEmLAwifffmIYfp6GMpUUeWlgFTToIUxVxX3cfQhIR4V\nfKXhomSBhJ1j3Y9ZiRL/S38zxo3ltjDmIrNl9FVqbAYYq6aR2k5llKDPLNYYDfaM\n/ubtKFL3OMWuOnzfebTiufRj79Vdc9TjaNLYQpFUEGdqkZSOgsAqXEKQGSAKnc6S\nUZNV34pYxbiHtL5CIHB/jSVeF30jVwDIwoxYyzVrIvNPb552y3NFKq7MYWoKIyEb\nO0mdnfe6OoXGZTu4fVCFS1U3The6CuEwgn+stiYuz7L+g0oNmsvsVl7MmorkBtZS\npITYnAhsOEy99Guh4LHVeSY1m+GOya+XZZjXhE4z0rwU3OSxKuZP5slX0oPMlk/0\nyn4fJmmkcYhBS1LrAlpbMWReBxfH3sYsRUQAI7QB7mB/E/4fUyPOPMLQf5y3bEy4\nygJN6YBWE0skdAcLaalxQkFvn6ZD06Lnyt3Zt/36pLvg6mhaZq1+qAfV9ndPXX2P\nM3j6rvkfy8/ehXQtBmJ9EpE1IricHgtdE6AYUQQMMIalRIujNXbW9tADJ+gW6zLp\nJyZj/pp0rDcd3Q2+0vqvfcn0wJP4gkQWqoN6maTFsafoGBCiD6tziHybqKoSYdQn\nuCAF+9XFLaE+Y6ua17yrMd8CAwEAAQ==\n-----END PUBLIC KEY-----\n","sign":"-----BEGIN PUBLIC KEY-----\nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAESSxgwkj2IkodgCYIeztmhQ22DyPW\n/z4Tzn3FRlE2diD51zgbqVLeRvU6gv5FGXc44oHn88TH9ycanBzrb42llw==\n-----END PUBLIC KEY-----\n","label":"cl-8-crm-blackhat-eu-sovereignwebsite","fingerprint":"sha256:0f72dde09a8b8c4f","signing_fingerprint":"sha256:90fe930d969da135"}"#),
    ]

    static func bundles(now: Date = Date()) -> [PKIBundle] {
        pinned.compactMap { pin in
            guard now <= pin.notAfter, let value = try? PKIJSON(parsing: Data(pin.json.utf8)), let bundle = try? PKIBundle(json: value),
                  fingerprint(pem: bundle.sign) == pin.signingFingerprint, bundle.signingFingerprint == pin.signingFingerprint,
                  fingerprint(pem: bundle.encrypt) == bundle.fingerprint else { return nil }
            return bundle
        }
    }

    /// The vault ids a pinned key may hand over; nil would mean any (no pin uses that).
    static func allows(_ signingFingerprint: String, _ vaultID: String) -> Bool {
        guard let pin = pinned.first(where: { $0.signingFingerprint == signingFingerprint }) else { return false }
        return pin.vaults.map { $0.contains(vaultID) } ?? true
    }

    /// pki.sgit.ai's fingerprint, computed here rather than read from the bundle (security S-5): "sha256:" and the first
    /// 16 hex of SHA-256 over the DER SubjectPublicKeyInfo inside the PEM.
    static func fingerprint(pem: String) -> String? {
        let body = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body) else { return nil }
        return "sha256:" + SHA256.hash(data: der).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

extension TeamVault {
    /// Opens the vault a sealed QR hands over, keeps its key (and token) in the Keychain, as `open(keyText:)` does.
    func open(sealed text: String, me: PKIIdentity, team: [PKIBundle] = CRMTeamKeys.bundles(), replacing: Bool = false) async throws -> CRMHandshake.Received {
        let received = try CRMHandshake.open(text, me: me, team: team)
        if !replacing, let current = self.vaultID, current != received.vaultID { throw CRMHandshake.Failure.anotherVaultIsOpen(current) }
        try await open(keyText: received.vaultKey)
        setToken(received.token ?? "")
        return received
    }
}
