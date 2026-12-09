import Foundation

/// Requests to GitHub's REST API for the read-only steps (backlog item G2): who am I, the installations of the
/// GitHub App, the repositories one installation allows, and one file or folder of one repository. This file builds
/// and checks requests only; sending them and reading the replies wait for recorded responses (G0, decision 004).
///
/// The token goes in the `Authorization` header and nowhere else (never in a URL), the API version is pinned, every
/// name and path is checked and encoded so a value cannot reach another endpoint, and `logLine` is the only text a
/// request may leave as, with `Redact` over it.
enum GitHubAPI {
    static let base = URL(string: "https://api.github.com")!
    /// GitHub's REST API version, pinned so a change on GitHub's side cannot change what the app reads.
    static let apiVersion = "2022-11-28"
    static let accept = "application/vnd.github+json"
    /// A plain name, no account or device in it.
    static let userAgent = "SGit-Vaults-iOS"
    /// GitHub's largest page.
    static let pageSize = 100

    enum Endpoint: Equatable, Sendable {
        /// `GET /user`: who the token belongs to.
        case user
        /// `GET /user/installations`: where the GitHub App is installed that this person can reach.
        case installations(page: Int)
        /// `GET /user/installations/{id}/repositories`: the repositories one installation allows.
        case installationRepositories(installationID: Int, page: Int)
        /// `GET /repos/{owner}/{repo}/contents/{path}`: one file, or the listing of one folder.
        case contents(owner: String, repo: String, path: String, ref: String?)
    }

    enum Refusal: Error, Equatable {
        case badToken
        case badOwner(String)
        case badRepo(String)
        case badPath(String)
        case badRef(String)
        case badNumber(Int)
    }

    /// The request for an endpoint, with the token in the `Authorization` header.
    static func request(_ endpoint: Endpoint, token: String) throws -> URLRequest {
        guard isToken(token) else { throw Refusal.badToken }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = base.host()
        var query: [URLQueryItem] = []
        switch endpoint {
        case .user:
            parts.percentEncodedPath = "/user"
        case .installations(let page):
            guard page >= 1 else { throw Refusal.badNumber(page) }
            parts.percentEncodedPath = "/user/installations"
            query = paging(page)
        case .installationRepositories(let id, let page):
            guard id >= 1 else { throw Refusal.badNumber(id) }
            guard page >= 1 else { throw Refusal.badNumber(page) }
            parts.percentEncodedPath = "/user/installations/\(id)/repositories"
            query = paging(page)
        case .contents(let owner, let repo, let path, let ref):
            guard isOwner(owner) else { throw Refusal.badOwner(owner) }
            guard isRepo(repo) else { throw Refusal.badRepo(repo) }
            let segments = try pathSegments(path)
            parts.percentEncodedPath = "/repos/\(owner)/\(repo)/contents" + segments.map { "/" + encode($0) }.joined()
            if let ref {
                guard isRef(ref) else { throw Refusal.badRef(ref) }
                query = [URLQueryItem(name: "ref", value: ref)]
            }
        }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw Refusal.badPath(parts.percentEncodedPath) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// The one line a request may be logged as: method, URL and the headers, the `Authorization` value replaced,
    /// and `Redact` over the whole line in case anything token-shaped got in another way. `Authorization` comes last,
    /// because `Redact` takes everything after it to the end of the line.
    static func logLine(_ request: URLRequest) -> String {
        var headers: [String] = []
        var authorized = false
        for (name, value) in (request.allHTTPHeaderFields ?? [:]).sorted(by: { $0.key < $1.key }) {
            if name.lowercased() == "authorization" { authorized = true } else { headers.append("\(name): \(value)") }
        }
        if authorized { headers.append("Authorization: \(Redact.mark)") }
        let line = "\(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "") " + headers.joined(separator: "; ")
        return Redact.text(line)
    }

    // MARK: Checks

    /// A token is one run of visible ASCII: nothing that could end the header or start another.
    static func isToken(_ token: String) -> Bool {
        token.count >= 8 && token.count <= 1024
            && token.range(of: #"^[A-Za-z0-9_.~+/=-]+$"#, options: .regularExpression) != nil
    }

    /// GitHub's own rule for a user or organisation: letters, digits and single hyphens inside, up to 39.
    static func isOwner(_ owner: String) -> Bool {
        owner.range(of: #"^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$"#, options: .regularExpression) != nil
    }

    static func isRepo(_ repo: String) -> Bool {
        repo != "." && repo != ".."
            && repo.range(of: #"^[A-Za-z0-9._-]{1,100}$"#, options: .regularExpression) != nil
    }

    /// A branch, tag or commit: no spaces, no `..`, no control characters, nothing that starts with `-` or `/`.
    static func isRef(_ ref: String) -> Bool {
        !ref.contains("..") && !ref.hasPrefix("-") && !ref.hasPrefix("/") && !ref.hasSuffix("/")
            && ref.range(of: #"^[A-Za-z0-9._/-]{1,255}$"#, options: .regularExpression) != nil
    }

    /// A path inside the repository, split into segments; empty means the top folder. No `.` or `..`, no empty
    /// segment, no leading slash: a path names something inside this repository and nothing else.
    static func pathSegments(_ path: String) throws -> [String] {
        if path.isEmpty { return [] }
        guard !path.hasPrefix("/"), path.count <= 1024 else { throw Refusal.badPath(path) }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for segment in segments {
            guard !segment.isEmpty, segment != ".", segment != "..",
                  !segment.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
                throw Refusal.badPath(path)
            }
        }
        return segments
    }

    /// One path segment, percent-encoded: only `A-Z a-z 0-9 - . _ ~` are left as they are.
    static func encode(_ segment: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func paging(_ page: Int) -> [URLQueryItem] {
        [URLQueryItem(name: "per_page", value: String(pageSize)), URLQueryItem(name: "page", value: String(page))]
    }
}
