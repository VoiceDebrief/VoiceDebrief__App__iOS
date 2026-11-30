import CryptoKit
import Foundation

// AWS Signature Version 4, in CryptoKit, with no AWS SDK (cell/specs/aws-access.md, item A1).
// Checked against AWS's own published test suite (Tests/SigV4SuiteVectors.swift).

/// Temporary AWS credentials for one step. They are never printed: `description`, `debugDescription` and the
/// mirror (what `dump`, string interpolation and the debugger show) hold no part of the key or the token.
struct AWSCredentials: Sendable, Equatable {
    let accessKeyID: String
    let secretAccessKey: String
    let sessionToken: String?
    let expiration: Date?

    init(accessKeyID: String, secretAccessKey: String, sessionToken: String? = nil, expiration: Date? = nil) {
        self.accessKeyID = accessKeyID
        self.secretAccessKey = secretAccessKey
        self.sessionToken = sessionToken
        self.expiration = expiration
    }
}

extension AWSCredentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "AWSCredentials(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// Signs an HTTP request for AWS with Signature Version 4 (header form).
enum SigV4 {
    struct Header: Sendable, Equatable {
        var name: String
        var value: String
    }

    /// A request as it goes on the wire: `path` and `query` percent-encoded as sent, `query` without the `?`.
    /// Headers are a list, not a dictionary, because a name may repeat.
    struct Request: Sendable, Equatable {
        var method: String
        var path: String
        var query: String
        var headers: [Header]
        var body: Data

        init(method: String, path: String, query: String = "", headers: [Header], body: Data = Data()) {
            self.method = method
            self.path = path
            self.query = query
            self.headers = headers
            self.body = body
        }
    }

    /// What signing produced. `headers` is the request's headers as they must be sent: the originals, with
    /// `X-Amz-Date` (and `X-Amz-Security-Token` when the credentials carry one) set, and `Authorization` added.
    struct Signed: Sendable, Equatable {
        let canonicalRequest: String
        let stringToSign: String
        let signedHeaders: String
        let signature: String
        let authorization: String
        let headers: [Header]
    }

    enum Failure: Error, Equatable {
        case noHost
        case notAnHTTPURL
    }

    static let algorithm = "AWS4-HMAC-SHA256"

    /// Signs `request`. A `Host` header is required. Amazon S3 (`service == "s3"`) keeps the path as sent; every
    /// other service has it normalised (dot segments and repeated slashes removed) and encoded once more.
    static func sign(_ request: Request, credentials: AWSCredentials, region: String, service: String,
                     date: Date) throws -> Signed {
        let stamp = amzDate(date)
        var headers = request.headers.filter { $0.name.lowercased() != "authorization" }
        set(&headers, "X-Amz-Date", stamp)
        if let token = credentials.sessionToken { set(&headers, "X-Amz-Security-Token", token) }
        guard headers.contains(where: { $0.name.lowercased() == "host" }) else { throw Failure.noHost }

        let (canonicalHeaderBlock, signedHeaders) = canonicalHeaders(headers)
        let canonical = [request.method.uppercased(),
                         canonicalPath(request.path, service: service),
                         canonicalQuery(request.query),
                         canonicalHeaderBlock,
                         signedHeaders,
                         hex(SHA256.hash(data: request.body))].joined(separator: "\n")
        let day = String(stamp.prefix(8))
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let toSign = [algorithm, stamp, scope, hex(SHA256.hash(data: Data(canonical.utf8)))].joined(separator: "\n")

        var key = Data("AWS4\(credentials.secretAccessKey)".utf8)
        for part in [day, region, service, "aws4_request"] { key = hmac(key, part) }
        let signature = hex(hmac(key, toSign))
        let credential = "Credential=\(credentials.accessKeyID)/\(scope)"
        let authorization = "\(algorithm) \(credential), SignedHeaders=\(signedHeaders), Signature=\(signature)"
        headers.append(Header(name: "Authorization", value: authorization))
        return Signed(canonicalRequest: canonical, stringToSign: toSign, signedHeaders: signedHeaders,
                      signature: signature, authorization: authorization, headers: headers)
    }

    /// Signs a `URLRequest` in place: adds `Host` from the URL, then the headers `sign` sets.
    static func sign(_ urlRequest: inout URLRequest, credentials: AWSCredentials, region: String, service: String,
                     date: Date = Date()) throws {
        guard let url = urlRequest.url,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https" || parts.scheme == "http" else { throw Failure.notAnHTTPURL }
        guard let host = parts.host, !host.isEmpty else { throw Failure.noHost }
        var headers = (urlRequest.allHTTPHeaderFields ?? [:])
            .filter { $0.key.lowercased() != "host" }
            .map { Header(name: $0.key, value: $0.value) }
        headers.append(Header(name: "Host", value: parts.port.map { "\(host):\($0)" } ?? host))
        let request = Request(method: urlRequest.httpMethod ?? "GET",
                              path: parts.percentEncodedPath,
                              query: parts.percentEncodedQuery ?? "",
                              headers: headers,
                              body: urlRequest.httpBody ?? Data())
        let signed = try sign(request, credentials: credentials, region: region, service: service, date: date)
        for header in signed.headers where header.name.lowercased() != "host" {
            urlRequest.setValue(header.value, forHTTPHeaderField: header.name)
        }
    }

    // MARK: The canonical request

    static func canonicalPath(_ path: String, service: String) -> String {
        let path = path.isEmpty ? "/" : path
        if service == "s3" { return path }
        var kept: [String] = []
        for segment in path.split(separator: "/", omittingEmptySubsequences: true) {
            if segment == "." { continue }
            if segment == ".." { _ = kept.popLast(); continue }
            kept.append(String(segment))
        }
        var out = "/" + kept.map(uriEncode).joined(separator: "/")
        if path.hasSuffix("/") && out != "/" { out += "/" }
        return out
    }

    /// Each name and value percent-decoded as sent, encoded again the AWS way, then sorted by name and value.
    static func canonicalQuery(_ query: String) -> String {
        // Written out step by step: as one chain of closures it is too much for the type checker.
        var pairs: [QueryPair] = []
        for part in query.split(separator: "&", omittingEmptySubsequences: true) {
            let halves = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(halves[0])
            let value: String = halves.count > 1 ? String(halves[1]) : ""
            let decodedName: String = name.removingPercentEncoding ?? name
            let decodedValue: String = value.removingPercentEncoding ?? value
            pairs.append(QueryPair(name: uriEncode(decodedName), value: uriEncode(decodedValue)))
        }
        pairs.sort(by: QueryPair.ordered)
        var parts: [String] = []
        for pair in pairs { parts.append(pair.name + "=" + pair.value) }
        return parts.joined(separator: "&")
    }

    private struct QueryPair {
        let name: String
        let value: String

        static func ordered(_ a: QueryPair, _ b: QueryPair) -> Bool {
            if a.name != b.name { return a.name < b.name }
            return a.value < b.value
        }
    }

    /// Names in lower case, sorted; a repeated name's values joined by commas in the order sent; each value
    /// trimmed with runs of spaces, tabs and line breaks folded to one space.
    static func canonicalHeaders(_ headers: [Header]) -> (block: String, signed: String) {
        var values: [String: [String]] = [:]
        for header in headers {
            let value = header.value
                .split(whereSeparator: isFoldedSpace)
                .joined(separator: " ")
            values[header.name.lowercased(), default: []].append(value)
        }
        let names: [String] = values.keys.sorted()
        var block = ""
        for name in names {
            let joined: String = (values[name] ?? []).joined(separator: ",")
            block += name + ":" + joined + "\n"
        }
        return (block, names.joined(separator: ";"))
    }

    /// RFC 3986 encoding as AWS asks: only `A-Z a-z 0-9 - . _ ~` are left as they are, everything else is
    /// `%XX` of its UTF-8 bytes, in upper case.
    static func uriEncode(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            if isUnreserved(byte) {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// `yyyyMMdd'T'HHmmss'Z'` in UTC, without a formatter (so no locale can change it).
    static func amzDate(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    // MARK: Helpers

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        if byte >= 0x41 && byte <= 0x5A { return true }     // A-Z
        if byte >= 0x61 && byte <= 0x7A { return true }     // a-z
        if byte >= 0x30 && byte <= 0x39 { return true }     // 0-9
        return byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E   // - . _ ~
    }

    private static func isFoldedSpace(_ c: Character) -> Bool {
        c == " " || c == "\t" || c.isNewline
    }

    private static func set(_ headers: inout [Header], _ name: String, _ value: String) {
        headers.removeAll { $0.name.lowercased() == name.lowercased() }
        headers.append(Header(name: name, value: value))
    }

    private static func hmac(_ key: Data, _ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
    }

    private static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
