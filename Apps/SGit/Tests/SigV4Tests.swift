import Foundation
import Testing
@testable import SGit

@Suite("AWS Signature Version 4")
struct SigV4Tests {
    /// The suite signs every case with these, at the time in its X-Amz-Date (20150830T123600Z).
    static let date = Date(timeIntervalSince1970: 1_440_938_160)
    static let credentials = AWSCredentials(accessKeyID: SigV4Suite.accessKeyID,
                                            secretAccessKey: SigV4Suite.secretAccessKey)
    /// The one case that signs with a session token gives it in the suite's notes, not in its request.
    static let suiteSessionToken = "6e86291e8372ff2a2260956d9b8aae1d763fbf315fa00fa31553b73ebf194267"

    /// Reads a raw request of the suite: `METHOD target HTTP/1.1`, header lines (a line that starts with white
    /// space continues the header above it), a blank line, the body. The target may hold a space.
    static func parse(_ raw: String) throws -> SigV4.Request {
        let split = raw.components(separatedBy: "\n\n")
        let head = split[0]
        let body = split.dropFirst().joined(separator: "\n\n")
        var lines = head.components(separatedBy: "\n")
        let first = lines.removeFirst()
        let method = try #require(first.split(separator: " ").first).description
        let start = first.index(first.startIndex, offsetBy: method.count + 1)
        let end = try #require(first.range(of: " HTTP/", options: .backwards)).lowerBound
        let target = String(first[start..<end])
        var headers: [SigV4.Header] = []
        for line in lines where !line.isEmpty {
            if let c = line.first, c == " " || c == "\t", !headers.isEmpty {
                headers[headers.count - 1].value += " " + line
            } else {
                let colon = try #require(line.firstIndex(of: ":"))
                headers.append(SigV4.Header(name: String(line[..<colon]),
                                            value: String(line[line.index(after: colon)...])))
            }
        }
        let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        return SigV4.Request(method: method, path: String(path[0]), query: path.count > 1 ? String(path[1]) : "",
                             headers: headers, body: Data(body.utf8))
    }

    @Test func theSuiteHasEveryCase() {
        #expect(SigV4Suite.vectors.count == 34)
        #expect(Set(SigV4Suite.vectors.map(\.name)).count == SigV4Suite.vectors.count)
    }

    @Test(arguments: SigV4Suite.vectors.map(\.name))
    func signsEachCaseOfAWSsTestSuite(_ name: String) throws {
        let vector = try #require(SigV4Suite.vectors.first { $0.name == name })
        let request = try Self.parse(vector.request)
        let credentials = name == "get-vanilla-with-session-token"
            ? AWSCredentials(accessKeyID: SigV4Suite.accessKeyID, secretAccessKey: SigV4Suite.secretAccessKey,
                             sessionToken: Self.suiteSessionToken)
            : Self.credentials
        let signed = try SigV4.sign(request, credentials: credentials, region: SigV4Suite.region,
                                    service: SigV4Suite.service, date: Self.date)
        #expect(signed.canonicalRequest == vector.canonicalRequest)
        #expect(signed.stringToSign == vector.stringToSign)
        #expect(signed.authorization == vector.authorization)
        #expect(signed.headers.filter { $0.name == "Authorization" }.map(\.value) == [vector.authorization])
    }

    @Test func aURLRequestIsSignedTheSameWayAsTheSuitesVanillaCase() throws {
        let vector = try #require(SigV4Suite.vectors.first { $0.name == "get-vanilla-query-order-key-case" })
        var request = URLRequest(url: try #require(URL(string: "https://example.amazonaws.com/?Param2=value2&Param1=value1")))
        request.httpMethod = "GET"
        try SigV4.sign(&request, credentials: Self.credentials, region: SigV4Suite.region,
                       service: SigV4Suite.service, date: Self.date)
        #expect(request.value(forHTTPHeaderField: "Authorization") == vector.authorization)
        #expect(request.value(forHTTPHeaderField: "X-Amz-Date") == "20150830T123600Z")
        #expect(request.value(forHTTPHeaderField: "X-Amz-Security-Token") == nil)
    }

    @Test func aSessionTokenIsSentAndSigned() throws {
        var request = URLRequest(url: try #require(URL(string: "https://example.amazonaws.com/")))
        let withToken = AWSCredentials(accessKeyID: SigV4Suite.accessKeyID,
                                       secretAccessKey: SigV4Suite.secretAccessKey,
                                       sessionToken: Self.suiteSessionToken)
        try SigV4.sign(&request, credentials: withToken, region: SigV4Suite.region,
                       service: SigV4Suite.service, date: Self.date)
        let vector = try #require(SigV4Suite.vectors.first { $0.name == "get-vanilla-with-session-token" })
        #expect(request.value(forHTTPHeaderField: "X-Amz-Security-Token") == Self.suiteSessionToken)
        #expect(request.value(forHTTPHeaderField: "Authorization") == vector.authorization)
    }

    @Test func anOldAuthorizationHeaderIsReplacedNotSigned() throws {
        let vector = try #require(SigV4Suite.vectors.first { $0.name == "get-vanilla" })
        var request = try Self.parse(vector.request)
        request.headers.append(SigV4.Header(name: "Authorization", value: "stale"))
        let signed = try SigV4.sign(request, credentials: Self.credentials, region: SigV4Suite.region,
                                    service: SigV4Suite.service, date: Self.date)
        #expect(signed.authorization == vector.authorization)
        #expect(signed.headers.filter { $0.name.lowercased() == "authorization" }.count == 1)
    }

    @Test func aRequestWithoutAHostIsRefused() {
        let request = SigV4.Request(method: "GET", path: "/", headers: [])
        #expect(throws: SigV4.Failure.noHost) {
            try SigV4.sign(request, credentials: Self.credentials, region: "eu-west-2", service: "sts", date: Self.date)
        }
    }

    @Test func s3KeepsThePathAsSentAndOtherServicesEncodeItAgain() {
        #expect(SigV4.canonicalPath("/my-object//example//photo.user", service: "s3") == "/my-object//example//photo.user")
        #expect(SigV4.canonicalPath("/my-object//example//photo.user", service: "service") == "/my-object/example/photo.user")
        #expect(SigV4.canonicalPath("/functions/arn%3Aaws%3Alambda", service: "lambda") == "/functions/arn%253Aaws%253Alambda")
        #expect(SigV4.canonicalPath("", service: "sts") == "/")
    }

    @Test func theDateIsAlwaysUTCInTheBasicFormat() {
        #expect(SigV4.amzDate(Self.date) == "20150830T123600Z")
        #expect(SigV4.amzDate(Date(timeIntervalSince1970: 0)) == "19700101T000000Z")
    }

    @Test func credentialsNeverShowTheirKeyOrToken() {
        let secret = AWSCredentials(accessKeyID: "AKIDEXAMPLE", secretAccessKey: "secret-part",
                                    sessionToken: "token-part", expiration: Self.date)
        var dumped = ""
        dump(secret, to: &dumped)
        for shown in ["\(secret)", String(describing: secret), String(reflecting: secret), dumped] {
            #expect(!shown.contains("secret-part"))
            #expect(!shown.contains("token-part"))
            #expect(!shown.contains("AKIDEXAMPLE"))
        }
    }
}
