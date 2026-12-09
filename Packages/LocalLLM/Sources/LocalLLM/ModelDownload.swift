import CryptoKit
import Foundation

/// Fetches a model's files from Hugging Face into a folder on the device, with plain URLSession.
/// A spike: the plan is an Apple-hosted asset pack later. A file already there at the right size is
/// not fetched again, so a download that was cut off carries on from the next file.
public enum ModelDownload {
    public struct RemoteFile: Decodable, Sendable, Equatable {
        public struct LFS: Decodable, Sendable, Equatable {
            public let sha256: String
        }
        public let rfilename: String
        public let size: Int64?
        /// Present for files kept in Git LFS (the weights): their SHA-256, checked after download.
        public let lfs: LFS?
    }

    struct Listing: Decodable {
        let sha: String
        let siblings: [RemoteFile]
    }

    public enum Failure: LocalizedError {
        case badResponse(String, Int)
        case nothingToFetch
        case hashMismatch(String)

        public var errorDescription: String? {
            switch self {
            case .badResponse(let what, let code): return "Hugging Face answered \(code) for \(what)."
            case .nothingToFetch: return "The model's listing had no files to fetch."
            case .hashMismatch(let name): return "\(name) did not match its published SHA-256 and was deleted. Download again."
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

    /// Downloads `repo` at `revision` (a branch or a commit) into `folder`. `pinned` is told the commit the
    /// revision resolved to, before any file is fetched, so that a retry can ask for exactly that commit.
    /// `progress` gets the bytes done and the bytes in all. Returns the commit the files came from.
    public static func fetch(repo: String, revision: String = "main", into folder: URL,
                             pinned: @escaping @Sendable (String) -> Void = { _ in },
                             progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> String {
        let listingURL = URL(string: "https://huggingface.co/api/models/\(repo)/revision/\(revision)?blobs=true")!
        let (data, response) = try await URLSession.shared.data(from: listingURL)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.badResponse("the model listing", code) }
        let listing = try JSONDecoder().decode(Listing.self, from: data)
        let files = listing.siblings.filter { wanted($0.rfilename) }
        guard !files.isEmpty else { throw Failure.nothingToFetch }
        pinned(listing.sha)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let total = files.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        var done: Int64 = 0
        progress(done, total)
        for file in files {
            try Task.checkCancellation()
            let target = folder.appending(path: file.rfilename)
            if let size = file.size, fileSize(target) == size, try matches(file, at: target) {
                done += size
                progress(done, total)
                continue
            }
            let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(listing.sha)/\(file.rfilename)")!
            let base = done
            try await fetchOne(url, to: target, name: file.rfilename) { received in
                progress(base + received, total)
            }
            guard try matches(file, at: target) else {
                try? FileManager.default.removeItem(at: target)
                throw Failure.hashMismatch(file.rfilename)
            }
            done += file.size ?? fileSize(target) ?? 0
            progress(done, total)
        }
        return listing.sha
    }

    /// True when the file has no published hash, or its SHA-256 is the published one. Read in 8 MB pieces.
    static func matches(_ file: RemoteFile, at url: URL) throws -> Bool {
        guard let expected = file.lfs?.sha256.lowercased() else { return true }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let piece = try handle.read(upToCount: 8 * 1024 * 1024), !piece.isEmpty {
            hasher.update(data: piece)
        }
        let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return actual == expected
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
