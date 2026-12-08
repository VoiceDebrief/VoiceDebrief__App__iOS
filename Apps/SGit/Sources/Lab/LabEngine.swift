import CryptoKit
import Foundation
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
    enum State: String, Sendable, Codable { case waiting, encrypting, ready, sending, sent, failed }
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
}
