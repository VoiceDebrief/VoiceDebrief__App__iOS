import Foundation
import Security

/// Seconds without a byte moving before an upload attempt is called stalled and tried again.
let labStallSeconds: TimeInterval = 45

/// Bytes sent by one request, and when they last moved. Written by URLSession's delegate queue, read by the watchdog.
final class LabByteMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = 0
    private var changed = Date()
    private var isStalled = false

    func update(_ value: Int) {
        lock.lock()
        if value != bytes { bytes = value; changed = Date() }
        lock.unlock()
    }

    var idleSeconds: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return Date().timeIntervalSince(changed)
    }

    var sent: Int { lock.lock(); defer { lock.unlock() }; return bytes }

    func markStalled() { lock.lock(); isStalled = true; lock.unlock() }
    var stalled: Bool { lock.lock(); defer { lock.unlock() }; return isStalled }
}

/// The time one request spent in each phase, from URLSessionTaskMetrics: where the time goes.
struct LabTiming: Identifiable, Sendable, Codable, Equatable {
    var id = UUID()
    let name: String
    let kind: String
    let dnsMs: Int
    let connectMs: Int
    let tlsMs: Int
    let sendMs: Int
    let waitMs: Int
    let receiveMs: Int
    let totalMs: Int
    let bytes: Int
    let proto: String
    let reused: Bool
    /// Each phase placed at its offset from the request's fetch start, in ms (POC 9's waterfall). Nil phases did not
    /// happen (a reused connection has no DNS, TCP or TLS).
    var spans: [LabSpan]? = nil
    var fetchStart: Date? = nil
    var requestStart: Date? = nil
    var responseEnd: Date? = nil
    /// Body bytes as URLSession counted them (countOfRequestBodyBytesSent, countOfResponseBodyBytesReceived).
    var bodySent: Int? = nil
    var bodyReceived: Int? = nil
    var tlsVersion: String? = nil

    /// Seconds from request start to response end: the time one request took to move its bytes.
    var requestSeconds: Double? {
        guard let requestStart, let responseEnd else { return nil }
        return responseEnd.timeIntervalSince(requestStart)
    }

    var mbps: Double { totalMs > 0 ? Double(bytes) * 8 / Double(totalMs) / 1000 : 0 }

    static func from(_ metrics: URLSessionTaskMetrics?, name: String, kind: String, bytes: Int, fallbackMs: Int) -> LabTiming {
        func ms(_ a: Date?, _ b: Date?) -> Int {
            guard let a, let b else { return 0 }
            return max(0, Int(b.timeIntervalSince(a) * 1000))
        }
        guard let metrics, let t = metrics.transactionMetrics.last else {
            return LabTiming(name: name, kind: kind, dnsMs: 0, connectMs: 0, tlsMs: 0, sendMs: 0, waitMs: 0, receiveMs: 0,
                             totalMs: fallbackMs, bytes: bytes, proto: "?", reused: false)
        }
        var timing = LabTiming(name: name, kind: kind,
                         dnsMs: ms(t.domainLookupStartDate, t.domainLookupEndDate),
                         connectMs: ms(t.connectStartDate, t.secureConnectionStartDate ?? t.connectEndDate),
                         tlsMs: ms(t.secureConnectionStartDate, t.secureConnectionEndDate),
                         sendMs: ms(t.requestStartDate, t.requestEndDate),
                         waitMs: ms(t.requestEndDate, t.responseStartDate),
                         receiveMs: ms(t.responseStartDate, t.responseEndDate),
                         totalMs: Int(metrics.taskInterval.duration * 1000),
                         bytes: bytes, proto: t.networkProtocolName ?? "?", reused: t.isReusedConnection)
        let base = t.fetchStartDate ?? metrics.taskInterval.start
        func span(_ phase: String, _ a: Date?, _ b: Date?) -> LabSpan? {
            guard let a, let b else { return nil }
            return LabSpan(phase: phase, start: a.timeIntervalSince(base) * 1000, end: b.timeIntervalSince(base) * 1000)
        }
        timing.spans = [span("DNS", t.domainLookupStartDate, t.domainLookupEndDate),
                        span("TCP", t.connectStartDate, t.secureConnectionStartDate ?? t.connectEndDate),
                        span("TLS", t.secureConnectionStartDate, t.secureConnectionEndDate),
                        span("Send", t.requestStartDate, t.requestEndDate),
                        span("Wait", t.requestEndDate, t.responseStartDate),
                        span("Receive", t.responseStartDate, t.responseEndDate)].compactMap { $0 }
        timing.fetchStart = t.fetchStartDate
        timing.requestStart = t.requestStartDate
        timing.responseEnd = t.responseEndDate
        timing.bodySent = Int(t.countOfRequestBodyBytesSent)
        timing.bodyReceived = Int(t.countOfResponseBodyBytesReceived)
        if let version = t.negotiatedTLSProtocolVersion {
            timing.tlsVersion = version == .TLSv13 ? "TLS 1.3" : version == .TLSv12 ? "TLS 1.2" : "TLS \(version.rawValue)"
        }
        return timing
    }

    /// One line for the log: every phase in milliseconds.
    var line: String {
        "\(name): total \(totalMs) ms = dns \(dnsMs) + tcp \(connectMs) + tls \(tlsMs) + send \(sendMs) + wait \(waitMs) + receive \(receiveMs)"
            + " · \(proto)\(reused ? ", reused connection" : ", new connection")"
            + (bytes > 0 ? " · \(LabFormat.bytes(bytes)) at \(String(format: "%.1f", mbps)) Mbit/s" : "")
    }
}

/// One phase of one request on the waterfall, in ms from the request's fetch start.
struct LabSpan: Sendable, Codable, Equatable {
    let phase: String
    let start: Double
    let end: Double
}

/// Watches one request: bytes sent (reported at most twice a second) and, at the end, its metrics.
final class LabTaskWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let meter = LabByteMeter()
    private let lock = NSLock()
    private var collected: URLSessionTaskMetrics?
    private var lastReport = Date.distantPast
    private let report: (@Sendable (Int) -> Void)?

    init(report: (@Sendable (Int) -> Void)? = nil) { self.report = report }

    var metrics: URLSessionTaskMetrics? { lock.lock(); defer { lock.unlock() }; return collected }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        meter.update(Int(totalBytesSent))
        lock.lock()
        let due = Date().timeIntervalSince(lastReport) >= 0.5 || totalBytesSent == totalBytesExpectedToSend
        if due { lastReport = Date() }
        lock.unlock()
        if due { report?(Int(totalBytesSent)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.lock(); collected = metrics; lock.unlock()
    }
}
