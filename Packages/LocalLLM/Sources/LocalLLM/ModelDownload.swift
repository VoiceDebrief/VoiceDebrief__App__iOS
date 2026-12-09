import CryptoKit
import Foundation

/// Fetches a model's files from Hugging Face into a folder on the device, with plain URLSession.
/// A spike: the plan is an Apple-hosted asset pack later. A file already there at the right size is
/// not fetched again, so a download that was cut off carries on from the next file.
public enum ModelDownload {
    public struct RemoteFile: Decodable, Sendable, Equatable {
        public struct LFS: Decodable, Sendable, Equatable {
            public let sha256: String
            public init(sha256: String) { self.sha256 = sha256 }
        }
        public let rfilename: String
        public let size: Int64?
        /// The file's Git blob id (SHA-1 of "blob <size>\0" and the bytes), checked after download for files
        /// that are not in LFS (configuration and tokenizer text).
        public let blobId: String?
        /// Present for files kept in Git LFS (the weights): their SHA-256, checked after download.
        public let lfs: LFS?

        public init(rfilename: String, size: Int64?, blobId: String? = nil, lfs: LFS? = nil) {
            self.rfilename = rfilename
            self.size = size
            self.blobId = blobId
            self.lfs = lfs
        }
    }

    struct Listing: Decodable {
        let sha: String
        let siblings: [RemoteFile]
    }

    public enum Failure: LocalizedError {
        case badResponse(String, Int)
        case nothingToFetch
        case hashMismatch(String)
        case notPinned(String)

        public var errorDescription: String? {
            switch self {
            case .badResponse(let what, let code): return "Hugging Face answered \(code) for \(what)."
            case .nothingToFetch: return "The model's listing had no files to fetch."
            case .hashMismatch(let name): return "\(name) did not match its published hash and was deleted. Download again."
            case .notPinned(let what): return "Hugging Face listed \(what), which is not the version this app was built for. Nothing was downloaded."
            }
        }
    }

    /// The files a model folder needs: configuration, tokenizer and weights. Not the README or pictures.
    public static func wanted(_ name: String) -> Bool {
        guard !name.contains("/") else { return false }
        let lower = name.lowercased()
        return lower.hasSuffix(".json") || lower.hasSuffix(".safetensors") || lower.hasSuffix(".txt")
            || lower.hasSuffix(".jinja")
    }

    /// Downloads `repo` at `revision` into `folder`. `revision` should be a full commit id: the listing must
    /// name that same commit, and every file is fetched from it. `expectedSHA256` pins the SHA-256 of the large
    /// files by name, written into the app, so the weights are checked against the app and not only against
    /// the listing that came with them. `progress` gets the bytes done and the bytes in all. Returns the commit.
    public static func fetch(repo: String, revision: String, expectedSHA256: [String: String] = [:], into folder: URL,
                             progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> String {
        let listingURL = URL(string: "https://huggingface.co/api/models/\(repo)/revision/\(revision)?blobs=true")!
        let (data, response) = try await URLSession.shared.data(from: listingURL)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.badResponse("the model listing", code) }
        let listing = try JSONDecoder().decode(Listing.self, from: data)
        let files = listing.siblings.filter { wanted($0.rfilename) }
        guard !files.isEmpty else { throw Failure.nothingToFetch }
        if revision.count == 40, listing.sha.lowercased() != revision.lowercased() {
            throw Failure.notPinned("commit \(listing.sha.prefix(10))")
        }
        for (name, sha) in expectedSHA256 {
            guard let file = files.first(where: { $0.rfilename == name }) else { throw Failure.notPinned("no \(name)") }
            if let listed = file.lfs?.sha256, listed.lowercased() != sha.lowercased() {
                throw Failure.notPinned("a different \(name)")
            }
        }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let total = files.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        var done: Int64 = 0
        progress(done, total)
        for file in files {
            try Task.checkCancellation()
            let target = folder.appending(path: file.rfilename)
            let expected = expectedSHA256[file.rfilename]
            if let size = file.size, fileSize(target) == size, try matches(file, at: target, expectedSHA256: expected) {
                done += size
                progress(done, total)
                continue
            }
            let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(listing.sha)/\(file.rfilename)")!
            let base = done
            try await fetchOne(url, to: target, name: file.rfilename) { received in
                progress(base + received, total)
            }
            guard try matches(file, at: target, expectedSHA256: expected) else {
                try? FileManager.default.removeItem(at: target)
                throw Failure.hashMismatch(file.rfilename)
            }
            done += file.size ?? fileSize(target) ?? 0
            progress(done, total)
        }
        return listing.sha
    }

    /// True when the file's bytes are the ones published: its SHA-256 (the app's pin, else the LFS listing), or
    /// else its Git blob id. A file with neither is accepted (none of Qwen3's). Read in 8 MB pieces.
    public static func matches(_ file: RemoteFile, at url: URL, expectedSHA256: String? = nil) throws -> Bool {
        if let expected = (expectedSHA256 ?? file.lfs?.sha256)?.lowercased() {
            var hasher = SHA256()
            try read(url) { hasher.update(data: $0) }
            return hex(hasher.finalize()) == expected
        }
        if let blobId = file.blobId?.lowercased(), let size = fileSize(url) {
            var hasher = Insecure.SHA1()  // Git's own object id; the commit pin and TLS are the protection
            hasher.update(data: Data("blob \(size)\0".utf8))
            try read(url) { hasher.update(data: $0) }
            return hex(hasher.finalize()) == blobId
        }
        return true
    }

    private static func read(_ url: URL, _ body: (Data) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let piece = try handle.read(upToCount: 8 * 1024 * 1024), !piece.isEmpty {
            body(piece)
        }
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? NSNumber)?.int64Value
    }

    private final class TaskBox: @unchecked Sendable {
        var task: URLSessionDownloadTask?
    }

    /// One file, with the bytes received reported about twice a second.
    private static func fetchOne(_ url: URL, to target: URL, name: String,
                                 received: @escaping @Sendable (Int64) -> Void) async throws {
        let box = TaskBox()
        let poll = Task {
            while !Task.isCancelled {
                if let task = box.task { received(task.countOfBytesReceived) }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { poll.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let task = URLSession.shared.downloadTask(with: url) { temporary, response, error in
                    if let error { continuation.resume(throwing: error); return }
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 200, let temporary else {
                        continuation.resume(throwing: Failure.badResponse(name, code)); return
                    }
                    do {
                        // The temporary file is deleted when this handler returns: move it now.
                        try? FileManager.default.removeItem(at: target)
                        try FileManager.default.moveItem(at: temporary, to: target)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                box.task = task
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }
}
