import Foundation
import LocalLLM
import Testing
@testable import VoiceDebrief

/// The local model's download checks (issue 054 review): every file is compared with a published hash.
/// No network: the hashes below are of the six bytes "hello\n", worked out with git and sha256sum.
struct ModelDownloadCheckTests {
    private func file(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "vd-download-check-\(UUID().uuidString)")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func aSmallFileIsCheckedAgainstItsGitBlobId() throws {
        let url = try file("hello\n")
        defer { try? FileManager.default.removeItem(at: url) }
        let good = ModelDownload.RemoteFile(rfilename: "config.json", size: 6, blobId: "ce013625030ba8dba906f756967f9e9ca394464a")
        let bad = ModelDownload.RemoteFile(rfilename: "config.json", size: 6, blobId: "0000000000000000000000000000000000000000")
        #expect(try ModelDownload.matches(good, at: url))
        #expect(try !ModelDownload.matches(bad, at: url))
    }

    @Test func theAppsOwnPinWinsOverTheListing() throws {
        let url = try file("hello\n")
        defer { try? FileManager.default.removeItem(at: url) }
        let sha = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
        let listed = ModelDownload.RemoteFile(rfilename: "model.safetensors", size: 6, lfs: .init(sha256: sha))
        #expect(try ModelDownload.matches(listed, at: url))
        #expect(try ModelDownload.matches(listed, at: url, expectedSHA256: sha))
        #expect(try !ModelDownload.matches(listed, at: url, expectedSHA256: String(repeating: "0", count: 64)))
    }

    @Test func theModelIsPinnedToOneCommitAndItsLargeFiles() {
        #expect(LocalModelFacts.revision.count == 40)
        #expect(Set(LocalModelFacts.sha256.keys) == ["model.safetensors", "tokenizer.json"])
        #expect(LocalModelFacts.sha256.values.allSatisfy { $0.count == 64 })
    }
}
