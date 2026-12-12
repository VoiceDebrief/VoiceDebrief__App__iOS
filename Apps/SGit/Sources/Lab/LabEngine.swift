import CryptoKit
import Foundation
import Security
import SGitVault

// The large-file lab (8 December 2026): proofs of concept for sending very large files, each one showing
// everything it does. See cell/large-files/ on the work/sgit-ios-cell branch for the brief and the maps.
//
// Every byte that leaves the device is encrypted: AES-256-GCM, one message over the SGMETA envelope
// (iv(12) || ciphertext || tag(16)), exactly what send.sgraph.ai's browser client makes. It is made a piece at a
// time (VaultGCMStream), so parts go up while the rest of the file is still being encrypted.

/// One line of the lab's log. Level 1 is the headline, 2 a stage, 3 every request, part and hash.
struct LabEvent: Identifiable, Sendable, Codable {
    var id = UUID()
    let ms: Int
    let level: Int
    let stage: String
    let text: String
    var part: Int? = nil
}

/// What happened to one part, for the parts grid and table.
struct LabPart: Identifiable, Sendable, Codable, Equatable {
    /// `held`: it gave up for now (six attempts) and is kept, encrypted, on this phone until it is tried again.
    /// `failed` is only read back from journals written by older builds.
    enum State: String, Sendable, Codable { case waiting, encrypting, ready, sending, sent, held, failed }
    let number: Int
    var bytes = 0
    var sentBytes = 0
    var state: State = .waiting
    var sha256 = ""
    var md5 = ""
    var etag = ""
    var attempts = 0
    var ms = 0
    var mbps = 0.0
    var id: Int { number }
}

/// The SGMETA envelope: the file name travels inside the ciphertext, never to the server.
enum LabEnvelope {
    static func header(filename: String) -> Data {
        let meta = (try? JSONSerialization.data(withJSONObject: ["filename": filename])) ?? Data("{}".utf8)
        var out = Data("SGMETA".utf8)
        out.append(0)
        let length = UInt32(meta.count).bigEndian
        withUnsafeBytes(of: length) { out.append(contentsOf: $0) }
        out.append(meta)
        return out
    }

    /// Bytes the server will hold for a file of `fileBytes`: iv, envelope and file, tag.
    static func ciphertextBytes(fileBytes: Int, filename: String) -> Int {
        12 + header(filename: filename).count + fileBytes + 16
    }

    static func parts(ciphertextBytes: Int, partBytes: Int) -> Int {
        max(1, (ciphertextBytes + partBytes - 1) / partBytes)
    }
}

/// How many parts may be in flight; changed while an upload runs. Zero pauses.
actor LabThrottle {
    private(set) var limit: Int
    private(set) var inFlight = 0
    init(limit: Int) { self.limit = limit }
    func set(_ value: Int) { limit = max(0, value) }
    func tryEnter() -> Bool {
        guard inFlight < limit else { return false }
        inFlight += 1
        return true
    }
    func leave() { inFlight = max(0, inFlight - 1) }
}

/// The SG/Send API calls a transfer needs (as recorded on dev.send.sgraph.ai on 8 December 2026).
struct LabSendClient: Sendable {
    let server: URL
    let token: String

    struct Created: Decodable, Sendable { let transfer_id: String }
    struct PartURL: Decodable, Sendable { let part_number: Int; let upload_url: String }
    struct Initiated: Decodable, Sendable { let upload_id: String; let part_urls: [PartURL]; let part_size: Int? }
    struct Capabilities: Decodable, Sendable { let multipart_upload: Bool?; let max_part_size: Int?; let min_part_size: Int? }
    struct DownloadURL: Decodable, Sendable { let download_url: String }

    struct Failure: LocalizedError {
        let path: String
        let status: Int
        let body: String
        var errorDescription: String? { "\(path) answered \(status): \(body)" }
    }

    private func url(_ path: String) -> URL {
        var text = server.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text + path)!
    }

    func call(_ method: String, _ path: String, json: [String: Any]? = nil, auth: Bool = true) async throws -> (Data, Int) {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        request.timeoutInterval = 120
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if auth { request.setValue(token, forHTTPHeaderField: "x-sgraph-access-token") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Failure(path: path, status: status, body: String(decoding: data.prefix(200), as: UTF8.self))
        }
        return (data, status)
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data, _ path: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw Failure(path: path, status: 200, body: "unexpected answer: " + String(decoding: data.prefix(200), as: UTF8.self))
        }
    }
}

/// What is kept on disk about an upload, written before and after every part, so nothing is lost if the app stops.
struct LabJournal: Codable, Sendable {
    var file: String
    var fileBytes: Int
    var ciphertextBytes: Int
    var partBytes: Int
    var transferId: String
    var started: Date
    var urlExpiresSeconds: Int?
    var parts: [LabPart]
    var plaintextSHA256 = ""
    var ciphertextSHA256 = ""
    var finished = false
    // For POC 4 (resume). Optional, so journals written before they existed still read. The key is not here: it is
    // in the Keychain (LabKeychain), this device only.
    var uploadId: String?
    var ivHex: String?
    var partURLs: [String: String]?
    var server: String?
    var filePath: String?
    var urlsIssued: Date?
    var paused: Bool?
    /// True once Stop told the server to drop the parts: it cannot be resumed.
    var dropped: Bool?
    // Link control (11 Dec 2026): when the link ends, its download limit (0: none), when this phone stopped it,
    // downloads this phone made itself (they count on the server), and an optional name for whom or what it was sent.
    var linkEnds: Date?
    var maxDownloads: Int?
    var stoppedAt: Date?
    var ownDownloads: Int?
    var label: String?
    /// The server's last answer about the link, kept so a list opens right before it asks again.
    var lastDownloadCount: Int?
    var lastServerStatus: String?
    /// The SHA-256 of the lab file as it was on the phone, and of the file it was made from when it is a copy (a smaller
    /// copy, or a photo without its location), with words for that copy: how a file's page finds its own links.
    var fileSHA256: String?
    var sourceSHA256: String?
    var copyLabel: String?
    /// The speed once a second while it ran: seconds from the start and Mbit/s.
    var speeds: [[Double]]?

    /// Seconds the part URLs have left, or nil when unknown.
    var urlSecondsLeft: TimeInterval? {
        guard let issued = urlsIssued, let life = urlExpiresSeconds else { return nil }
        return issued.addingTimeInterval(TimeInterval(life)).timeIntervalSinceNow
    }

    var sentCount: Int { parts.filter { !$0.etag.isEmpty }.count }

    /// Parts still on the server, part URLs still valid for more than a minute, and not finished.
    var canResume: Bool { !finished && dropped != true && uploadId != nil && (urlSecondsLeft ?? 0) > 60 }

    static func all() -> [LabJournal] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { try? decoder.decode(LabJournal.self, from: Data(contentsOf: $0)) }
            .sorted { $0.started > $1.started }
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.folder.appending(path: "\(transferId).json"))
        LabKeychain.remove(transferId)
        LabKeychain.remove("stop.\(transferId)")
    }

    static func load(_ transferId: String) -> LabJournal? { all().first { $0.transferId == transferId } }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "lab/journal", directoryHint: .isDirectory)
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(self) {
            try? data.write(to: Self.folder.appending(path: "\(transferId).json"), options: .atomic)
        }
    }
}

enum LabHex {
    static func of<D: Digest>(_ digest: D) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}

/// The base64url form a send.sgit.ai link carries (43 characters for 32 bytes).
enum LabKeyText {
    static func of(_ key: SymmetricKey) -> String {
        key.withUnsafeBytes { Data($0) }.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The bytes of a base64url key, padded or not.
    static func data(_ text: String) -> Data? {
        var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while standard.count % 4 != 0 { standard.append("=") }
        return Data(base64Encoded: standard)
    }
}

/// A run's log written line by line to the app's folder, so the last run can still be read and sent after the app
/// was closed.
enum LabLogFile {
    static func url(_ name: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "lab/\(name).jsonl")
    }

    static func reset(_ name: String) {
        let target = url(name)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data().write(to: target, options: .atomic)
    }

    static func append(_ name: String, _ event: LabEvent) {
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(0x0A)
        let target = url(name)
        if let handle = try? FileHandle(forWritingTo: target) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? line.write(to: target)
        }
    }

    static func load(_ name: String) -> [LabEvent] {
        load(url: url(name))
    }

    static func load(url: URL) -> [LabEvent] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(LabEvent.self, from: Data($0)) }
    }

    static var archiveFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "lab/runs", directoryHint: .isDirectory)
    }

    /// Before a new run starts, the last run's log is moved to lab/runs/, keeping the newest `keep`.
    static func archive(_ name: String, keep: Int = 10) {
        let source = url(name)
        guard let size = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return }
        let folder = archiveFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? FileManager.default.moveItem(at: source, to: folder.appending(path: "\(name) \(stamp).jsonl"))
        let old = archived().filter { $0.lastPathComponent.hasPrefix(name) }
        for extra in old.dropFirst(keep) { try? FileManager.default.removeItem(at: extra) }
    }

    /// Archived run logs, newest first.
    static func archived() -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: archiveFolder, includingPropertiesForKeys: nil)) ?? []
        return found.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}

/// Parts that gave up for now, kept as ciphertext on this phone so they can be sent again without encrypting the file
/// again. Ciphertext only: nothing here can be read without the key, which is in the Keychain.
enum LabSpool {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "lab/spool", directoryHint: .isDirectory)
    }

    static func url(_ transferId: String, _ number: Int) -> URL {
        folder.appending(path: transferId, directoryHint: .isDirectory).appending(path: "\(number).part")
    }

    static func keep(_ data: Data, _ transferId: String, _ number: Int) throws {
        let target = url(transferId, number)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    static func read(_ transferId: String, _ number: Int) -> Data? { try? Data(contentsOf: url(transferId, number)) }
    static func drop(_ transferId: String, _ number: Int) { try? FileManager.default.removeItem(at: url(transferId, number)) }
    static func drop(_ transferId: String) {
        try? FileManager.default.removeItem(at: folder.appending(path: transferId, directoryHint: .isDirectory))
    }
}

/// A send.sgit.ai link, or the part after the #: a transfer id and its key.
struct LabLink: Equatable, Sendable {
    let transferId: String
    let keyText: String

    /// Accepts `https://send.sgit.ai/open/#<id>/<key>`, any URL with that fragment, or `<id>/<key>`.
    static func parse(_ text: String) -> LabLink? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = body.lastIndex(of: "#") { body = String(body[body.index(after: hash)...]) }
        let pieces = body.split(separator: "/").map(String.init)
        guard pieces.count == 2 else { return nil }
        let id = pieces[0], key = pieces[1]
        let idOK = !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard idOK, key.count == 43, LabKeyText.data(key)?.count == 32 else { return nil }
        return LabLink(transferId: id, keyText: key)
    }

    var key: SymmetricKey? { LabKeyText.data(keyText).map { SymmetricKey(data: $0) } }
    var url: String { "https://send.sgit.ai/open/#\(transferId)/\(keyText)" }
}

/// A transfer's key, kept for resuming, in the Keychain on this device only (decision 005: keys never in files).
enum LabKeychain {
    private static let service = "ai.sgit.vaults.app.lab"

    static func save(_ transferId: String, key: SymmetricKey) {
        remove(transferId)
        let data = key.withUnsafeBytes { Data($0) }
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: transferId, kSecValueData as String: data,
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load(_ transferId: String) -> SymmetricKey? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: transferId, kSecReturnData as String: true]
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return SymmetricKey(data: data)
    }

    static func remove(_ transferId: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: transferId]
        SecItemDelete(query as CFDictionary)
    }
}

extension Data {
    var labHex: String { map { String(format: "%02x", $0) }.joined() }

    init?(labHex text: String) {
        guard text.count % 2 == 0 else { return nil }
        var out = Data(capacity: text.count / 2)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        self = out
    }
}
