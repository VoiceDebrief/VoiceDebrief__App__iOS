import Foundation
import Testing
@testable import SGit

// The requests only. No reply from GitHub is parsed here: that waits for recorded responses (G0, decision 004).

@Suite("GitHub API requests")
struct GitHubAPITests {
    // Built in pieces so this file holds no token-shaped literal for the repository's secret scan.
    static let token = "gh" + "u_" + String(repeating: "Ab1x", count: 9)

    @Test func whoAmI() throws {
        let request = try GitHubAPI.request(.user, token: Self.token)
        #expect(request.url?.absoluteString == "https://api.github.com/user")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.token)")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "SGit-Vaults-iOS")
        #expect(request.httpBody == nil)
    }

    @Test func installationsAndTheirRepositoriesArePaged() throws {
        #expect(try GitHubAPI.request(.installations(page: 1), token: Self.token).url?.absoluteString
                == "https://api.github.com/user/installations?per_page=100&page=1")
        #expect(try GitHubAPI.request(.installationRepositories(installationID: 4242, page: 3), token: Self.token).url?.absoluteString
                == "https://api.github.com/user/installations/4242/repositories?per_page=100&page=3")
        for bad in [0, -1] {
            #expect(throws: GitHubAPI.Refusal.badNumber(bad)) { try GitHubAPI.request(.installations(page: bad), token: Self.token) }
            #expect(throws: GitHubAPI.Refusal.badNumber(bad)) {
                try GitHubAPI.request(.installationRepositories(installationID: bad, page: 1), token: Self.token)
            }
        }
    }

    @Test func aFileOrFolderOfOneRepository() throws {
        let file = try GitHubAPI.request(.contents(owner: "voicedebrief", repo: "VoiceDebrief__App__iOS",
                                                   path: "website/plan/index.md", ref: "dev"), token: Self.token)
        #expect(file.url?.absoluteString
                == "https://api.github.com/repos/voicedebrief/VoiceDebrief__App__iOS/contents/website/plan/index.md?ref=dev")
        let top = try GitHubAPI.request(.contents(owner: "a-b", repo: "r.x", path: "", ref: nil), token: Self.token)
        #expect(top.url?.absoluteString == "https://api.github.com/repos/a-b/r.x/contents")
        let spaced = try GitHubAPI.request(.contents(owner: "a", repo: "r", path: "My notes/día 1#2?.md", ref: nil), token: Self.token)
        #expect(spaced.url?.absoluteString == "https://api.github.com/repos/a/r/contents/My%20notes/d%C3%ADa%201%232%3F.md")
    }

    @Test func aValueCannotReachAnotherEndpoint() {
        for path in ["../../user", "a/../b", "/etc", "a//b", "a/./b", "a/", "line\nbreak"] {
            #expect(throws: GitHubAPI.Refusal.badPath(path)) {
                try GitHubAPI.request(.contents(owner: "a", repo: "r", path: path, ref: nil), token: Self.token)
            }
        }
        for owner in ["", "-a", "a-", "a--b", "a/b", "a b", String(repeating: "a", count: 40), "..", "a?x=1"] {
            #expect(throws: GitHubAPI.Refusal.badOwner(owner)) {
                try GitHubAPI.request(.contents(owner: owner, repo: "r", path: "", ref: nil), token: Self.token)
            }
        }
        for repo in ["", ".", "..", "r/x", "r x", "r?x", String(repeating: "r", count: 101)] {
            #expect(throws: GitHubAPI.Refusal.badRepo(repo)) {
                try GitHubAPI.request(.contents(owner: "a", repo: repo, path: "", ref: nil), token: Self.token)
            }
        }
        for ref in ["", "a..b", "-x", "/x", "x/", "a b", "a&page=2"] {
            #expect(throws: GitHubAPI.Refusal.badRef(ref)) {
                try GitHubAPI.request(.contents(owner: "a", repo: "r", path: "", ref: ref), token: Self.token)
            }
        }
    }

    @Test func theTokenGoesOnlyInTheAuthorizationHeader() throws {
        for endpoint: GitHubAPI.Endpoint in [.user, .installations(page: 1),
                                             .installationRepositories(installationID: 1, page: 1),
                                             .contents(owner: "a", repo: "r", path: "x.md", ref: "main")] {
            let request = try GitHubAPI.request(endpoint, token: Self.token)
            #expect(request.url?.absoluteString.contains(Self.token) == false)
            let others = (request.allHTTPHeaderFields ?? [:]).filter { $0.key != "Authorization" }
            #expect(!others.values.contains { $0.contains(Self.token) })
        }
    }

    @Test func aTokenThatCouldBreakTheHeaderIsRefused() {
        for token in ["", "short", "abc defghij", "abcdefgh\r\nX-Evil: 1", "abcdefgh\n"] {
            #expect(throws: GitHubAPI.Refusal.badToken) { try GitHubAPI.request(.user, token: token) }
        }
    }

    @Test func theLogLineNeverHoldsTheToken() throws {
        let request = try GitHubAPI.request(.contents(owner: "a", repo: "r", path: "x.md", ref: nil), token: Self.token)
        let line = GitHubAPI.logLine(request)
        #expect(!line.contains(Self.token))
        #expect(line.contains("Authorization: \(Redact.mark)"))
        #expect(line.hasPrefix("GET https://api.github.com/repos/a/r/contents/x.md"))
        #expect(line.contains("X-GitHub-Api-Version: 2022-11-28"))
        #expect(line.contains("User-Agent: SGit-Vaults-iOS"))
        #expect(line.hasSuffix("Authorization: \(Redact.mark)"))
        // A token that slipped into the URL some other way is still taken out by Redact.
        var leaked = request
        leaked.url = URL(string: "https://api.github.com/user?access_token=\(Self.token)")
        #expect(!GitHubAPI.logLine(leaked).contains(Self.token))
    }
}
