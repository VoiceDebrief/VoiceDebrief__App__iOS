import CryptoKit
import Foundation
import Observation
import SGitVault

/// A CRM vault in the web CRM's layout (`crm.mjs`), opened by its key: the CRM team vault, or any other CRM vault
/// a person was given. The key comes to the device from a person, by QR code or pasted text, never through an
/// agent; it is kept in this device's Keychain. Answers are written as one signed commit straight to the vault,
/// the same files the web CRM's `answerFiles` writes, so the web CRM shows the answer when it next reads.
@MainActor
@Observable
final class TeamVault {
    enum Problem: LocalizedError, Equatable {
        case noVault, readOnly, needsToken
        var errorDescription: String? {
            switch self {
            case .noVault: return "No CRM vault is open."
            case .readOnly: return "This key can read the vault but not change it. Ask for the full vault key."
            case .needsToken: return "Writing to the vault server needs its access token."
            }
        }
    }

    static let keyName = "team-vault-key"
    static let tokenName = "vault-access-token"

    private let store: any SecretStore
    private let remote: any VaultRemoteTransport
    private let writesNeedToken: Bool
    private let cacheRoot: URL
    private let signerOverride: (() throws -> any VaultCommitSigner)?
    let log = VaultTrafficLog()

    private(set) var crm = WebCRM(files: [:])
    private(set) var vaultID: String?
    /// The made-up decision, when no vault is open: answers are kept in memory only.
    private(set) var madeUp = false
    private(set) var loading = false
    private(set) var hasToken = false
    private var key: VaultKey?
    private var handle: SGitVault?
    private var memoryFiles: [String: Data] = [:]

    init(store: any SecretStore = KeychainStore(), remote: (any VaultRemoteTransport)? = nil,
         cacheRoot: URL? = nil, signer: (() throws -> any VaultCommitSigner)? = nil) {
        self.store = store
        self.remote = remote ?? HTTPVaultTransport()
        self.writesNeedToken = remote == nil
        self.cacheRoot = cacheRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "crm-team", directoryHint: .isDirectory)
        self.signerOverride = signer
        hasToken = store.get(Self.tokenName) != nil
    }

    static let signerName = "team-commit-signer"

    /// This device's signing key for answers: made once, kept in the Keychain on this device only.
    func signer() throws -> any VaultCommitSigner {
        if let signerOverride { return try signerOverride() }
        if let data = store.get(Self.signerName), let stored = try? JSONDecoder().decode(CRMVault.StoredSigner.self, from: data),
           let key = try? P256.Signing.PrivateKey(rawRepresentation: stored.privateKey) {
            return SoftwareCommitSigner(privateKey: key, keyId: stored.keyId)
        }
        let key = P256.Signing.PrivateKey()
        let made = SoftwareCommitSigner(privateKey: key)
        store.set(Self.signerName, try JSONEncoder().encode(CRMVault.StoredSigner(keyId: made.keyId, privateKey: key.rawRepresentation)))
        return made
    }

    /// This device's signing fingerprint, as the CRM keeps it in a person's keys[].fp (pki.sgit.ai keys.js
    /// `fingerprint`): "sha256:" and the first 16 hex of SHA-256 over the key's DER SubjectPublicKeyInfo.
    var deviceFingerprint: String? {
        guard let signer = try? signer() else { return nil }
        return Self.signingFingerprint(pem: signer.publicKeyPEM)
    }

    /// The device key as a QR code's text (crm/device-key/v1, agreed with cl-1.crm.design): the public signing key itself,
    /// so the browser recomputes the fingerprint rather than trusting it. No k1 code: this key has no RSA half.
    func deviceQRText(label: String) -> String? {
        guard let signer = try? signer() else { return nil }
        return Self.deviceQRText(pem: signer.publicKeyPEM, label: label)
    }

    nonisolated static func deviceQRText(pem: String, label: String) -> String? {
        guard let key = try? P256.Signing.PublicKey(pemRepresentation: pem), let fp = signingFingerprint(pem: pem) else { return nil }
        let sign = key.derRepresentation.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let object: OrderedJSON = .object([("v", .number("1")), ("kind", .string("crm/device-key/v1")), ("fp", .string(fp)),
                                           ("label", .string(WebCRM.slice(label.trimmingCharacters(in: .whitespacesAndNewlines), 80))),
                                           ("sign", .string(sign))])
        return compact(object)
    }

    /// JSON.stringify(value) with no spaces.
    nonisolated static func compact(_ v: OrderedJSON) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n
        case .string(let s): return OrderedJSON.quote(s)
        case .array(let a): return "[" + a.map(compact).joined(separator: ",") + "]"
        case .object(let o): return "{" + o.map { OrderedJSON.quote($0.0) + ":" + compact($0.1) }.joined(separator: ",") + "}"
        }
    }

    nonisolated static func signingFingerprint(pem: String) -> String? {
        guard let key = try? P256.Signing.PublicKey(pemRepresentation: pem) else { return nil }
        let hex = SHA256.hash(data: key.derRepresentation).map { String(format: "%02x", $0) }.joined()
        return "sha256:" + hex.prefix(16)
    }

    var hasSavedKey: Bool { store.get(Self.keyName) != nil }
    var canWrite: Bool { madeUp || key?.writeKey != nil }

    /// Open decisions first, then answered ones; each by company id.
    var decisions: [OrderedJSON] {
        crm.decisions.sorted { a, b in
            let aDone = a["answer"].map { $0 != .null } ?? false, bDone = b["answer"].map { $0 != .null } ?? false
            if aDone != bDone { return !aDone }
            return (a["due"]?.string ?? "9999") < (b["due"]?.string ?? "9999")
        }
    }

    // MARK: Opening

    /// Opens the vault saved on this device, if there is one.
    func openSaved() async throws {
        guard let data = store.get(Self.keyName), let text = String(data: data, encoding: .utf8) else { return }
        try await open(keyText: text, save: false)
    }

    /// Opens a CRM vault by its key (pasted or scanned) and keeps the key in the Keychain.
    func open(keyText: String, save: Bool = true) async throws {
        loading = true
        defer { loading = false }
        let text = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = try await SGitVault.deriveKey(from: text, log: log)
        let handle = SGitVault(address: VaultAddress(vaultId: key.vaultId), readKey: key.readKey, cache: cacheRoot, log: log,
                               transport: remote, branch: "current")
        self.key = key
        self.handle = handle
        vaultID = key.vaultId
        madeUp = false
        if save { store.set(Self.keyName, Data(text.utf8)) }
        try await reload()
    }

    /// The made-up decision from the web CRM's demo, to try the screen with. Nothing is written anywhere.
    func openMadeUp() {
        forget()
        memoryFiles = MadeUpDecision.data
        crm = WebCRM(files: memoryFiles)
        madeUp = true
    }

    /// Reads the CRM's files again from the vault.
    func reload() async throws {
        if madeUp { crm = WebCRM(files: memoryFiles); return }
        guard let handle else { throw Problem.noVault }
        _ = try await handle.pull()
        var files: [String: Data] = [:]
        for file in try await handle.files() where WebCRM.wanted(file.path) && file.size <= 1_000_000 {
            files[file.path] = try await handle.read(file.path)
        }
        crm = WebCRM(files: files)
    }

    /// Forgets the vault on this device: its key leaves the Keychain.
    func forget() {
        store.set(Self.keyName, nil)
        key = nil
        handle = nil
        vaultID = nil
        madeUp = false
        crm = WebCRM(files: [:])
    }

    func setToken(_ token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        store.set(Self.tokenName, t.isEmpty ? nil : Data(t.utf8))
        hasToken = !t.isEmpty
    }

    // MARK: Answering

    /// Answers a decision as a person: the decision's answer and its board item, in one signed commit.
    /// Returns the commit id (or "made-up" when nothing was written).
    @discardableResult
    func answer(org: String, option: String, note: String, by: String, at: Date = Date()) async throws -> String {
        if let problem = crm.stageProblems.first { throw WebCRM.Problem.refused(problem) }
        let out = try crm.answerFiles(org: org, option: option, note: note, by: by, at: WebCRM.isoNow(at))
        if madeUp {
            for f in out { memoryFiles[f.path] = f.data }
            crm = WebCRM(files: memoryFiles)
            return "made-up"
        }
        guard let handle, let key else { throw Problem.noVault }
        guard let writeKey = key.writeKey else { throw Problem.readOnly }
        let token = store.get(Self.tokenName).flatMap { String(data: $0, encoding: .utf8) }
        if writesNeedToken && token == nil { throw Problem.needsToken }
        let label = (crm.decision(for: org)?["options"]?.array ?? []).first { $0["id"]?.string == option }?["label"]?.string ?? option
        let changes: [String: Data?] = Dictionary(uniqueKeysWithValues: out.map { ($0.path, Optional($0.data)) })
        let result = try await handle.commit(changes, message: "Decision \(org) answered by \(by): \(label) (SGit CRM on iOS)",
                                             branch: "current", signer: try signer(), writeKey: writeKey,
                                             accessToken: token, writer: remote)
        try await reload()
        return result.commit.commitId
    }
}
