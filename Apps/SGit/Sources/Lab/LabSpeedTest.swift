import Charts
import CryptoKit
import Foundation
import Observation
import SwiftUI

/// One measured transfer for POC 9's upload and download cards.
struct LabSpeedSample: Identifiable, Sendable, Codable {
    var id = UUID()
    /// "upload" or "download".
    let kind: String
    /// "1 part" or "4 in parallel" for uploads; "Whole file" or "4 ranges" for downloads.
    let mode: String
    let sizeMiB: Int
    let round: Int
    /// Body bytes as URLSession counted them.
    let bytes: Int
    /// One request: its request start to response end. Four in parallel: wall time, the earliest fetch start to the
    /// latest response end, never the sum of the parts.
    let seconds: Double
    /// Each request on one seconds axis from the first fetch start: one lane for one request, four for four.
    let lanes: [LabLane]
    var mbps: Double { seconds > 0 ? Double(bytes) * 8 / seconds / 1_000_000 : 0 }
}

struct LabLane: Identifiable, Sendable, Codable {
    var id = UUID()
    let label: String
    let start: Double
    let end: Double
}

enum LabStats {
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Wall time and lanes for requests that ran together: from the earliest fetch start to the latest response end.
    static func wall(_ timings: [LabTiming], labels: [String], fallback: Double) -> (seconds: Double, lanes: [LabLane]) {
        let starts = timings.compactMap { $0.fetchStart ?? $0.requestStart }
        let ends = timings.compactMap(\.responseEnd)
        guard let first = starts.min(), let last = ends.max(), starts.count == timings.count, ends.count == timings.count else {
            return (fallback, [])
        }
        let lanes = zip(timings, labels).map { timing, label in
            LabLane(label: label, start: ((timing.fetchStart ?? timing.requestStart) ?? first).timeIntervalSince(first),
                    end: (timing.responseEnd ?? last).timeIntervalSince(first))
        }
        return (last.timeIntervalSince(first), lanes)
    }

    /// "1.8× faster" or "0.9×, slower".
    static func compare(_ a: Double, _ b: Double) -> String {
        guard a > 0 else { return "" }
        let ratio = b / a
        return ratio >= 1 ? String(format: "%.1f× faster", ratio) : String(format: "%.1f×, slower", ratio)
    }

    static func speed(_ mbps: Double) -> String { mbps >= 100 ? String(format: "%.0f", mbps) : String(format: "%.1f", mbps) }
}

/// POC 9: where the time goes on this network. Handshakes (cold and reused connections), uploads (one part against
/// four in parallel) and downloads (whole file against four ranges), at 5, 10 or 20 MiB, each repeated, every request
/// split into DNS, TCP, TLS, send, wait and receive. The test files are random bytes, encrypted like everything else.
@MainActor
@Observable
final class LabSpeedRun {
    static let shared = LabSpeedRun()

    struct Result: Identifiable, Sendable, Codable {
        var id = UUID()
        let name: String
        let kind: String
        let bytes: Int
        let seconds: Double
        var mbps: Double { seconds > 0 ? Double(bytes) * 8 / seconds / 1_000_000 : 0 }
    }

    var running = false
    var step = ""
    var progress = 0.0
    /// What the run is doing now: "handshake", "upload", "download" or "m-lab".
    var stage = ""
    /// M-Lab results.
    var results: [Result] = []
    var handshakes: [LabTiming] = []
    var samples: [LabSpeedSample] = []
    var timings: [LabTiming] = []
    var events: [LabEvent] = []
    var problem: String?
    var problemStage: String?
    var stoppedAt: String?
    @ObservationIgnored private var clock = Date()
    @ObservationIgnored private var task: Task<Void, Never>?

    private init() { events = LabLogFile.load(Self.logName) }

    static let logName = "poc9-last-test"

    func log(_ level: Int, _ stage: String, _ text: String) {
        let event = LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text)
        events.append(event)
        LabLogFile.append(Self.logName, event)
    }

    private func setStep(_ text: String, stage: String, progress: Double) {
        step = text
        self.stage = stage
        self.progress = progress
        log(2, "step", text)
    }

    private func add(_ result: Result) {
        results.append(result)
        log(1, result.kind, "\(result.name): \(LabFormat.bytes(result.bytes)) in \(String(format: "%.2f", result.seconds)) s = \(String(format: "%.2f", result.mbps)) Mbit/s")
    }

    private func add(_ sample: LabSpeedSample) {
        samples.append(sample)
        log(1, sample.kind, "\(sample.mode), \(sample.sizeMiB) MiB, round \(sample.round): \(LabFormat.bytes(sample.bytes)) in \(String(format: "%.3f", sample.seconds)) s = \(String(format: "%.1f", sample.mbps)) Mbit/s")
    }

    private func add(_ timing: LabTiming) {
        timings.append(timing)
        log(3, "timing", timing.line)
    }

    private func addHandshake(_ timing: LabTiming) {
        handshakes.append(timing)
        add(timing)
    }

    private func finish(_ problem: String?, cancelled: Bool = false) {
        if cancelled {
            stoppedAt = step
            log(1, "stopped", "Stopped by you at \(step)")
        } else {
            self.problem = problem
            problemStage = problem == nil ? nil : stage
            if let problem { log(1, "failed", problem) }
        }
        running = false
        step = problem == nil && !cancelled ? "Done" : step
        stage = ""
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Runs the handshakes, then for each size and repeat: upload 1 part, upload 4 in parallel, download whole, download
    /// 4 ranges.
    func start(sizes: [Int], repeats: Int, server: URL, token: String) {
        guard !running else { return }
        running = true
        problem = nil
        problemStage = nil
        stoppedAt = nil
        results = []
        handshakes = []
        samples = []
        timings = []
        LabLogFile.archive(Self.logName)
        events = []
        clock = Date()
        LabLogFile.reset(Self.logName)
        UIApplication.shared.isIdleTimerDisabled = true
        log(1, "plan", "Network test against \(server.host() ?? server.absoluteString): sizes \(sizes.map { "\($0) MiB" }.joined(separator: ", ")), \(repeats) repeat\(repeats == 1 ? "" : "s")")
        let client = LabSendClient(server: server, token: token)
        task = Task.detached { [weak self] in
            guard let self else { return }
            do {
                let total = Double(1 + sizes.count * repeats * 4)
                var done = 0.0
                await self.setStep("Handshakes: 3 cold, 2 reused", stage: "handshake", progress: 0)
                try await self.handshakes(server: server)
                done += 1
                for size in sizes {
                    for round in 1...repeats {
                        try Task.checkCancellation()
                        await self.setStep("Upload, \(size) MiB, 1 part (\(round) of \(repeats))", stage: "upload", progress: done / total)
                        let transfer = try await self.uploadOne(client: client, sizeMiB: size, round: round)
                        done += 1
                        await self.setStep("Upload, \(size) MiB, 4 parts in parallel (\(round) of \(repeats))", stage: "upload", progress: done / total)
                        try await self.uploadFour(client: client, sizeMiB: size, round: round)
                        done += 1
                        await self.setStep("Download, \(size) MiB, whole file (\(round) of \(repeats))", stage: "download", progress: done / total)
                        let url = try await self.downloadURL(client: client, transferId: transfer.id)
                        try await self.downloadWhole(url: url, sizeMiB: size, round: round)
                        done += 1
                        await self.setStep("Download, \(size) MiB, 4 ranges (\(round) of \(repeats))", stage: "download", progress: done / total)
                        try await self.downloadRanges(url: url, total: transfer.bytes, sizeMiB: size, round: round)
                        done += 1
                    }
                }
                await self.finish(nil)
            } catch is CancellationError {
                await self.finish(nil, cancelled: true)
            } catch {
                if Task.isCancelled { await self.finish(nil, cancelled: true) } else { await self.finish(error.localizedDescription) }
            }
        }
    }

    func startMLab() {
        guard !running else { return }
        running = true
        problem = nil
        stoppedAt = nil
        results = []
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task.detached { [weak self] in
            guard let self else { return }
            do {
                try await self.mlab()
                await self.finish(nil)
            } catch is CancellationError {
                await self.finish(nil, cancelled: true)
            } catch {
                await self.finish(error.localizedDescription)
            }
        }
    }

    func stop() { task?.cancel() }

    // MARK: The tests

    private nonisolated func handshakes(server: URL) async throws {
        let url = server.appending(path: "api/info/health")
        let reused = URLSession(configuration: .ephemeral)
        defer { reused.finishTasksAndInvalidate() }
        _ = try? await reused.data(from: url)   // opens the connection the reused rows use
        for index in 1...5 {
            try Task.checkCancellation()
            let cold = index <= 3
            let session = cold ? URLSession(configuration: .ephemeral) : reused
            let watcher = LabTaskWatcher()
            let started = Date()
            let (_, response) = try await session.data(for: URLRequest(url: url), delegate: watcher)
            if cold { session.finishTasksAndInvalidate() }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let name = cold ? "Cold \(index)" : "Reused \(index - 3)"
            let timing = LabTiming.from(watcher.metrics, name: name, kind: "handshake", bytes: 0,
                                        fallbackMs: Int(Date().timeIntervalSince(started) * 1000))
            await addHandshake(timing)
            await log(3, "handshake", "GET /api/info/health answered \(status)")
        }
    }

    /// Random-looking bytes: zeros sealed with a fresh key, so exactly `sizeMiB` MiB of ciphertext.
    private nonisolated func testFile(sizeMiB: Int) throws -> Data {
        let total = sizeMiB * 1_048_576
        return try AES.GCM.seal(Data(count: total - 28), using: SymmetricKey(size: .bits256)).combined ?? Data()
    }

    private nonisolated func open(client: LabSendClient, bytes: Int, parts: Int) async throws -> (id: String, upload: LabSendClient.Initiated) {
        let expiresAt = Int(Date().addingTimeInterval(3600).timeIntervalSince1970 * 1000)
        var t = Date()
        let (createdData, _) = try await client.call("POST", "/api/transfers/create", json: [
            "file_size_bytes": bytes, "content_type_hint": "application/octet-stream", "max_downloads": 0, "expires_at": expiresAt])
        let created = try client.decode(LabSendClient.Created.self, createdData, "transfers/create")
        await log(3, "api", "POST /api/transfers/create in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        t = Date()
        let (initData, _) = try await client.call("POST", "/api/presigned/initiate", json: [
            "transfer_id": created.transfer_id, "file_size_bytes": bytes, "num_parts": parts])
        let initiated = try client.decode(LabSendClient.Initiated.self, initData, "presigned/initiate")
        await log(3, "api", "POST /api/presigned/initiate in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        return (created.transfer_id, initiated)
    }

    /// One PUT of the whole file, completed, so the downloads can fetch it.
    private nonisolated func uploadOne(client: LabSendClient, sizeMiB: Int, round: Int) async throws -> (id: String, bytes: Int) {
        let sealed = try testFile(sizeMiB: sizeMiB)
        let (id, upload) = try await open(client: client, bytes: sealed.count, parts: 1)
        guard let item = upload.part_urls.first else { throw LabSendClient.Failure(path: "initiate", status: 0, body: "no part URL") }
        let started = Date()
        let (etag, timing) = try await put(item, data: sealed, name: "Upload \(sizeMiB) MiB, 1 part")
        let fallback = Date().timeIntervalSince(started)
        _ = try await client.call("POST", "/api/presigned/complete", json: [
            "transfer_id": id, "upload_id": upload.upload_id, "parts": [["part_number": 1, "etag": etag]]])
        _ = try await client.call("POST", "/api/transfers/complete/\(id)")
        let wall = LabStats.wall([timing], labels: ["1 part"], fallback: fallback)
        await add(LabSpeedSample(kind: "upload", mode: "1 part", sizeMiB: sizeMiB, round: round,
                                 bytes: timing.bodySent ?? sealed.count, seconds: timing.requestSeconds ?? fallback, lanes: wall.lanes))
        return (id, sealed.count)
    }

    /// Four PUTs at once, a quarter each. Parts under S3's 5 MiB minimum cannot be completed, so the upload is cancelled
    /// afterwards: only the time to move the bytes is measured.
    private nonisolated func uploadFour(client: LabSendClient, sizeMiB: Int, round: Int) async throws {
        let sealed = try testFile(sizeMiB: sizeMiB)
        let (id, upload) = try await open(client: client, bytes: sealed.count, parts: 4)
        let quarter = (sealed.count + 3) / 4
        let items = upload.part_urls.sorted { $0.part_number < $1.part_number }.prefix(4)
        let started = Date()
        let timings = try await withThrowingTaskGroup(of: (Int, LabTiming).self, returning: [LabTiming].self) { group in
            for item in items {
                let from = (item.part_number - 1) * quarter
                let chunk = sealed.subdata(in: min(from, sealed.count)..<min(sealed.count, from + quarter))
                group.addTask {
                    let result = try await self.put(item, data: chunk, name: "Upload \(sizeMiB) MiB, part \(item.part_number) of 4")
                    return (item.part_number, result.1)
                }
            }
            var found: [(Int, LabTiming)] = []
            for try await pair in group { found.append(pair) }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let fallback = Date().timeIntervalSince(started)
        _ = try? await client.call("POST", "/api/presigned/cancel/\(id)/\(upload.upload_id)")
        let wall = LabStats.wall(timings, labels: (1...timings.count).map { "Part \($0)" }, fallback: fallback)
        let bytes = timings.reduce(0) { $0 + ($1.bodySent ?? $1.bytes) }
        await add(LabSpeedSample(kind: "upload", mode: "4 in parallel", sizeMiB: sizeMiB, round: round, bytes: bytes,
                                 seconds: wall.seconds, lanes: wall.lanes))
    }

    private nonisolated func put(_ item: LabSendClient.PartURL, data: Data, name: String) async throws -> (String, LabTiming) {
        guard let url = URL(string: item.upload_url) else {
            throw LabSendClient.Failure(path: "part \(item.part_number)", status: 0, body: "no URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 120
        let watcher = LabTaskWatcher()
        let started = Date()
        let (_, response) = try await URLSession.shared.upload(for: request, from: data, delegate: watcher)
        let http = response as? HTTPURLResponse
        let timing = LabTiming.from(watcher.metrics, name: name, kind: "upload", bytes: data.count,
                                    fallbackMs: Int(Date().timeIntervalSince(started) * 1000))
        await add(timing)
        guard let etag = http?.value(forHTTPHeaderField: "ETag"), (200..<300).contains(http?.statusCode ?? 0) else {
            throw LabSendClient.Failure(path: "part \(item.part_number)", status: http?.statusCode ?? 0, body: "no ETag")
        }
        return (etag, timing)
    }

    private nonisolated func downloadURL(client: LabSendClient, transferId: String) async throws -> URL {
        let (data, _) = try await client.call("GET", "/api/presigned/download-url/\(transferId)", auth: false)
        let answer = try client.decode(LabSendClient.DownloadURL.self, data, "presigned/download-url")
        guard let url = URL(string: answer.download_url) else {
            throw LabSendClient.Failure(path: "presigned/download-url", status: 200, body: "no address")
        }
        return url
    }

    private nonisolated func get(_ url: URL, range: ClosedRange<Int>?, name: String) async throws -> LabTiming {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let range { request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range") }
        let watcher = LabTaskWatcher()
        let started = Date()
        let (data, response) = try await URLSession.shared.data(for: request, delegate: watcher)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw LabSendClient.Failure(path: name, status: status, body: "download refused") }
        let timing = LabTiming.from(watcher.metrics, name: name, kind: "download", bytes: data.count,
                                    fallbackMs: Int(Date().timeIntervalSince(started) * 1000))
        await add(timing)
        return timing
    }

    private nonisolated func downloadWhole(url: URL, sizeMiB: Int, round: Int) async throws {
        let started = Date()
        let timing = try await get(url, range: nil, name: "Download \(sizeMiB) MiB, whole file")
        let fallback = Date().timeIntervalSince(started)
        let wall = LabStats.wall([timing], labels: ["Whole file"], fallback: fallback)
        await add(LabSpeedSample(kind: "download", mode: "Whole file", sizeMiB: sizeMiB, round: round,
                                 bytes: timing.bodyReceived ?? timing.bytes, seconds: timing.requestSeconds ?? fallback, lanes: wall.lanes))
    }

    private nonisolated func downloadRanges(url: URL, total: Int, sizeMiB: Int, round: Int) async throws {
        let quarter = (total + 3) / 4
        let started = Date()
        let timings = try await withThrowingTaskGroup(of: (Int, LabTiming).self, returning: [LabTiming].self) { group in
            for index in 0..<4 {
                let low = index * quarter
                let high = min(total, low + quarter) - 1
                guard high >= low else { continue }
                group.addTask {
                    let timing = try await self.get(url, range: low...high, name: "Download \(sizeMiB) MiB, range \(index + 1) of 4")
                    return (index, timing)
                }
            }
            var found: [(Int, LabTiming)] = []
            for try await pair in group { found.append(pair) }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let fallback = Date().timeIntervalSince(started)
        let wall = LabStats.wall(timings, labels: (1...timings.count).map { "Range \($0)" }, fallback: fallback)
        let bytes = timings.reduce(0) { $0 + ($1.bodyReceived ?? $1.bytes) }
        await add(LabSpeedSample(kind: "download", mode: "4 ranges", sizeMiB: sizeMiB, round: round, bytes: bytes,
                                 seconds: wall.seconds, lanes: wall.lanes))
    }

    // MARK: M-Lab (ndt7), only when the person asks, after the note that M-Lab publishes the IP address and results

    private nonisolated func mlab() async throws {
        await setStep("M-Lab: finding the nearest server", stage: "m-lab", progress: 0)
        var components = URLComponents(string: "https://locate.measurementlab.net/v2/nearest/ndt/ndt7")!
        components.queryItems = [URLQueryItem(name: "client_name", value: "sgit-vaults-lab"),
                                 URLQueryItem(name: "client_version", value: "1")]
        var request = URLRequest(url: components.url!)
        request.setValue("sgit-vaults-lab/1", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 204 { throw LabSendClient.Failure(path: "M-Lab", status: 204, body: "M-Lab has no capacity right now; try again later") }
        guard status == 200 else { throw LabSendClient.Failure(path: "M-Lab locate", status: status, body: String(decoding: data.prefix(160), as: UTF8.self)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let first = (json?["results"] as? [[String: Any]])?.first, let urls = first["urls"] as? [String: String],
              let down = urls["wss:///ndt/v7/download"].flatMap(URL.init(string:)),
              let up = urls["wss:///ndt/v7/upload"].flatMap(URL.init(string:)) else {
            throw LabSendClient.Failure(path: "M-Lab locate", status: status, body: "no server in the answer")
        }
        let location = first["location"] as? [String: Any]
        let place = [location?["city"] as? String, location?["country"] as? String].compactMap { $0 }.joined(separator: ", ")
        let machine = (first["machine"] as? String) ?? "?"
        await log(2, "m-lab", "Server \(machine)\(place.isEmpty ? "" : " in \(place)")")

        await setStep("M-Lab: download, about 10 s", stage: "m-lab", progress: 0.2)
        let downloaded = try await mlabDownload(down)
        await add(Result(name: "M-Lab download\(place.isEmpty ? "" : " (\(place))")", kind: "m-lab", bytes: downloaded.bytes, seconds: downloaded.seconds))
        if let rtt = downloaded.minRTTms { await log(1, "m-lab", String(format: "Smallest round trip to M-Lab: %.1f ms", rtt)) }

        try Task.checkCancellation()
        await setStep("M-Lab: upload, about 10 s", stage: "m-lab", progress: 0.6)
        let uploaded = try await mlabUpload(up)
        await add(Result(name: "M-Lab upload\(place.isEmpty ? "" : " (\(place))")", kind: "m-lab", bytes: uploaded.bytes, seconds: uploaded.seconds))
    }

    private nonisolated func mlabDownload(_ url: URL) async throws -> (bytes: Int, seconds: Double, minRTTms: Double?) {
        let socket = URLSession.shared.webSocketTask(with: url, protocols: ["net.measurementlab.ndt.v7"])
        socket.resume()
        let started = Date()
        var bytes = 0
        var minRTT: Double?
        while Date().timeIntervalSince(started) < 13 {
            try Task.checkCancellation()
            let message: URLSessionWebSocketTask.Message
            do { message = try await socket.receive() } catch { break }   // the server closes when the test ends
            switch message {
            case .data(let chunk): bytes += chunk.count
            case .string(let text):
                if let measured = Self.measurement(text), let rtt = measured.minRTTus { minRTT = Double(rtt) / 1000 }
            @unknown default: break
            }
        }
        socket.cancel(with: .normalClosure, reason: nil)
        return (bytes, Date().timeIntervalSince(started), minRTT)
    }

    private nonisolated func mlabUpload(_ url: URL) async throws -> (bytes: Int, seconds: Double) {
        let socket = URLSession.shared.webSocketTask(with: url, protocols: ["net.measurementlab.ndt.v7"])
        socket.resume()
        let server = LabServerCount()
        let listener = Task {
            while !Task.isCancelled {
                guard let message = try? await socket.receive() else { return }
                if case .string(let text) = message, let measured = Self.measurement(text), let received = measured.bytesReceived,
                   let elapsed = measured.elapsedUs, elapsed > 0 {
                    server.set(bytes: received, seconds: Double(elapsed) / 1_000_000)
                }
            }
        }
        // Random bytes, so nothing on the way can compress them; messages grow from 8 KiB as the spec suggests.
        var buffer = Data(count: 1 << 20)
        buffer.withUnsafeMutableBytes { raw in
            for index in 0..<raw.count { raw[index] = UInt8.random(in: 0...255) }
        }
        var size = 1 << 13
        var total = 0
        let started = Date()
        while Date().timeIntervalSince(started) < 10 {
            try Task.checkCancellation()
            do { try await socket.send(.data(buffer.prefix(size))) } catch { break }
            total += size
            if size < (1 << 20) && size < total / 16 { size *= 2 }
        }
        let seconds = Date().timeIntervalSince(started)
        try? await Task.sleep(for: .milliseconds(500))
        listener.cancel()
        socket.cancel(with: .normalClosure, reason: nil)
        if let measured = server.value, measured.seconds > 0 {
            await log(3, "m-lab", "Upload measured by the M-Lab server: \(LabFormat.bytes(measured.bytes)) in \(String(format: "%.1f", measured.seconds)) s; by this phone: \(LabFormat.bytes(total)) in \(String(format: "%.1f", seconds)) s")
            return (measured.bytes, measured.seconds)
        }
        return (total, seconds)
    }

    private struct NDTMeasurement { var minRTTus: Int?; var bytesReceived: Int?; var elapsedUs: Int? }

    private nonisolated static func measurement(_ text: String) -> NDTMeasurement? {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        let tcp = json["TCPInfo"] as? [String: Any]
        return NDTMeasurement(minRTTus: (tcp?["MinRTT"] as? NSNumber)?.intValue,
                           bytesReceived: (tcp?["BytesReceived"] as? NSNumber)?.intValue,
                           elapsedUs: (tcp?["ElapsedTime"] as? NSNumber)?.intValue)
    }

    /// The whole test as JSON, for an agent.
    func telemetry() -> String {
        struct Report: Encodable {
            let type = "sgit.ai/lab/speed/v1"
            let app: String
            let results: [Result]
            let handshakes: [LabTiming]
            let samples: [LabSpeedSample]
            let timings: [LabTiming]
            let events: [LabEvent]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let report = Report(app: "SGit Vaults \(AppInfo.shortVersion())", results: results, handshakes: handshakes, samples: samples,
                            timings: timings, events: events)
        return (try? encoder.encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// What the M-Lab server reported it received, written by the listening task and read at the end.
final class LabServerCount: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (bytes: Int, seconds: Double)?
    func set(bytes: Int, seconds: Double) { lock.lock(); stored = (bytes, seconds); lock.unlock() }
    var value: (bytes: Int, seconds: Double)? { lock.lock(); defer { lock.unlock() }; return stored }
}
