import Charts
import CryptoKit
import Foundation
import Observation
import SwiftUI

/// POC 9: where the time goes on this network. Handshakes (new and reused connections), uploads (one part, four
/// parts one at a time, four in parallel) and downloads (whole, four ranges in parallel), every request split into
/// DNS, TCP, TLS, send, wait and receive. The test files are random bytes, encrypted like everything else sent.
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
    var results: [Result] = []
    var timings: [LabTiming] = []
    var events: [LabEvent] = []
    var problem: String?
    @ObservationIgnored private var clock = Date()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastTransfer: (id: String, bytes: Int)?

    private init() {}

    func log(_ level: Int, _ stage: String, _ text: String) {
        events.append(LabEvent(ms: Int(Date().timeIntervalSince(clock) * 1000), level: level, stage: stage, text: text))
    }

    private func setStep(_ text: String) {
        step = text
        log(2, "step", text)
    }

    private func add(_ result: Result) {
        results.append(result)
        log(1, result.kind, "\(result.name): \(LabFormat.bytes(result.bytes)) in \(String(format: "%.2f", result.seconds)) s = \(String(format: "%.2f", result.mbps)) Mbit/s")
    }

    private func add(_ timing: LabTiming) {
        timings.append(timing)
        log(3, "timing", timing.line)
    }

    private func finish(_ problem: String?) {
        self.problem = problem
        if let problem { log(1, "failed", problem) }
        running = false
        step = problem == nil ? "Done" : "Stopped"
        UIApplication.shared.isIdleTimerDisabled = false
    }

    enum Which: Sendable { case all, handshake, upload, download }

    func start(_ which: Which, server: URL, token: String) {
        guard !running else { return }
        running = true
        problem = nil
        if which == .all { results = []; timings = []; events = []; clock = Date() }
        UIApplication.shared.isIdleTimerDisabled = true
        let client = LabSendClient(server: server, token: token)
        let previous = lastTransfer
        task = Task.detached { [weak self] in
            guard let self else { return }
            do {
                if which == .all || which == .handshake { try await self.handshakes(server: server) }
                if which == .all || which == .upload { try await self.uploads(client: client) }
                if which == .all || which == .download {
                    guard let transfer = await self.lastTransfer ?? previous else {
                        throw LabSendClient.Failure(path: "download", status: 0, body: "run an upload test first: the download test fetches what it sent")
                    }
                    try await self.downloads(client: client, transfer: transfer)
                }
                await self.finish(nil)
            } catch is CancellationError {
                await self.finish("Stopped by you")
            } catch {
                await self.finish(error.localizedDescription)
            }
        }
    }

    func stop() { task?.cancel() }

    private func remember(_ transfer: (id: String, bytes: Int)) { lastTransfer = transfer }

    // MARK: The tests

    private nonisolated func handshakes(server: URL) async throws {
        await setStep("Handshakes: 3 on new connections, 2 on a reused one")
        let url = server.appending(path: "api/info/health")
        let reused = URLSession(configuration: .ephemeral)
        defer { reused.finishTasksAndInvalidate() }
        for index in 1...5 {
            try Task.checkCancellation()
            let fresh = index <= 3
            let session = fresh ? URLSession(configuration: .ephemeral) : reused
            if !fresh && index == 4 { _ = try? await reused.data(from: url) }   // warm the reused connection
            let watcher = LabTaskWatcher()
            let started = Date()
            let (_, response) = try await session.data(for: URLRequest(url: url), delegate: watcher)
            if fresh { session.finishTasksAndInvalidate() }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let timing = LabTiming.from(watcher.metrics, name: "handshake \(index) (\(fresh ? "new" : "reused"))", kind: "handshake",
                                        bytes: 0, fallbackMs: Int(Date().timeIntervalSince(started) * 1000))
            await add(timing)
            await log(3, "handshake", "GET /api/info/health answered \(status)")
        }
    }

    private nonisolated func uploads(client: LabSendClient) async throws {
        let part = 5 * 1024 * 1024
        for (parts, together) in [(1, 1), (4, 1), (4, 4)] {
            try Task.checkCancellation()
            let name = parts == 1 ? "upload 1 part" : (together == 1 ? "upload 4 parts, one at a time" : "upload 4 parts in parallel")
            await setStep("\(name) (\(parts * 5) MiB)")
            // Encrypted with a fresh key, so what reaches the server is ciphertext, exactly parts × 5 MiB.
            let total = parts * part
            let plain = Data(count: total - 28)
            let sealed = try AES.GCM.seal(plain, using: SymmetricKey(size: .bits256)).combined ?? Data()
            let expiresAt = Int(Date().addingTimeInterval(3600).timeIntervalSince1970 * 1000)
            var t = Date()
            let (createdData, _) = try await client.call("POST", "/api/transfers/create", json: [
                "file_size_bytes": sealed.count, "content_type_hint": "application/octet-stream", "max_downloads": 0, "expires_at": expiresAt])
            let created = try client.decode(LabSendClient.Created.self, createdData, "transfers/create")
            await log(3, "api", "POST /api/transfers/create in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            t = Date()
            let (initData, _) = try await client.call("POST", "/api/presigned/initiate", json: [
                "transfer_id": created.transfer_id, "file_size_bytes": sealed.count, "num_parts": parts])
            let initiated = try client.decode(LabSendClient.Initiated.self, initData, "presigned/initiate")
            await log(3, "api", "POST /api/presigned/initiate in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            let started = Date()
            var etags: [Int: String] = [:]
            if together == 1 {
                for item in initiated.part_urls.sorted(by: { $0.part_number < $1.part_number }) {
                    let (number, etag) = try await putPart(item, sealed: sealed, part: part, name: name)
                    etags[number] = etag
                }
            } else {
                try await withThrowingTaskGroup(of: (Int, String).self) { group in
                    for item in initiated.part_urls {
                        group.addTask { try await self.putPart(item, sealed: sealed, part: part, name: name) }
                    }
                    for try await (number, etag) in group { etags[number] = etag }
                }
            }
            let seconds = Date().timeIntervalSince(started)
            let list: [[String: Any]] = (1...parts).map { ["part_number": $0, "etag": etags[$0] ?? ""] }
            _ = try await client.call("POST", "/api/presigned/complete", json: [
                "transfer_id": created.transfer_id, "upload_id": initiated.upload_id, "parts": list])
            _ = try await client.call("POST", "/api/transfers/complete/\(created.transfer_id)")
            await add(Result(name: name, kind: "upload", bytes: sealed.count, seconds: seconds))
            if parts == 4 { await remember((created.transfer_id, sealed.count)) }
        }
    }

    private nonisolated func putPart(_ item: LabSendClient.PartURL, sealed: Data, part: Int, name: String) async throws -> (Int, String) {
        guard let url = URL(string: item.upload_url) else {
            throw LabSendClient.Failure(path: "part \(item.part_number)", status: 0, body: "no URL")
        }
        let from = (item.part_number - 1) * part
        let chunk = sealed.subdata(in: from..<min(sealed.count, from + part))
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.timeoutInterval = 120
        let watcher = LabTaskWatcher()
        let started = Date()
        let (_, response) = try await URLSession.shared.upload(for: request, from: chunk, delegate: watcher)
        let http = response as? HTTPURLResponse
        await add(LabTiming.from(watcher.metrics, name: "\(name), part \(item.part_number)", kind: "upload", bytes: chunk.count,
                                 fallbackMs: Int(Date().timeIntervalSince(started) * 1000)))
        guard let etag = http?.value(forHTTPHeaderField: "ETag"), (200..<300).contains(http?.statusCode ?? 0) else {
            throw LabSendClient.Failure(path: "part \(item.part_number)", status: http?.statusCode ?? 0, body: "no ETag")
        }
        return (item.part_number, etag)
    }

    private nonisolated func downloads(client: LabSendClient, transfer: (id: String, bytes: Int)) async throws {
        await setStep("Download the 20 MiB test file, whole")
        let (data, _) = try await client.call("GET", "/api/presigned/download-url/\(transfer.id)", auth: false)
        let answer = try client.decode(LabSendClient.DownloadURL.self, data, "presigned/download-url")
        guard let url = URL(string: answer.download_url) else { return }
        var started = Date()
        let watcher = LabTaskWatcher()
        let (whole, _) = try await URLSession.shared.data(for: URLRequest(url: url), delegate: watcher)
        await add(LabTiming.from(watcher.metrics, name: "download whole", kind: "download", bytes: whole.count,
                                 fallbackMs: Int(Date().timeIntervalSince(started) * 1000)))
        await add(Result(name: "download whole", kind: "download", bytes: whole.count, seconds: Date().timeIntervalSince(started)))

        try Task.checkCancellation()
        await setStep("Download the same file in 4 ranges in parallel")
        let quarter = (transfer.bytes + 3) / 4
        started = Date()
        let received = try await withThrowingTaskGroup(of: Int.self, returning: Int.self) { group in
            for index in 0..<4 {
                let low = index * quarter
                let high = min(transfer.bytes, low + quarter) - 1
                guard high >= low else { continue }
                group.addTask {
                    var request = URLRequest(url: url)
                    request.setValue("bytes=\(low)-\(high)", forHTTPHeaderField: "Range")
                    let watcher = LabTaskWatcher()
                    let began = Date()
                    let (chunk, _) = try await URLSession.shared.data(for: request, delegate: watcher)
                    await self.add(LabTiming.from(watcher.metrics, name: "download range \(index + 1)", kind: "download",
                                                  bytes: chunk.count, fallbackMs: Int(Date().timeIntervalSince(began) * 1000)))
                    return chunk.count
                }
            }
            var sum = 0
            for try await count in group { sum += count }
            return sum
        }
        await add(Result(name: "download 4 ranges in parallel", kind: "download", bytes: received, seconds: Date().timeIntervalSince(started)))
    }

    /// The whole test as JSON, for an agent.
    func telemetry() -> String {
        struct Report: Encodable {
            let type = "sgit.ai/lab/speed/v1"
            let app: String
            let results: [Result]
            let timings: [LabTiming]
            let events: [LabEvent]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let report = Report(app: "SGit Vaults \(AppInfo.shortVersion())", results: results, timings: timings, events: events)
        return (try? encoder.encode(report)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

struct LabSpeedView: View {
    let shelf: VaultShelf
    @Bindable private var run = LabSpeedRun.shared
    @AppStorage("lab.server") private var serverText = "https://dev.send.sgraph.ai"

    private static let phases = ["dns", "tcp", "tls", "send", "wait", "receive"]

    var body: some View {
        List {
            Section {
                if run.running {
                    Label(run.step, systemImage: "hourglass")
                    Button("Stop", role: .destructive) { run.stop() }
                } else {
                    Button { go(.all) } label: { Label("Run every test", systemImage: "speedometer") }
                    Button("Handshakes only") { go(.handshake) }
                    Button("Uploads only (35 MiB in all)") { go(.upload) }
                    Button("Downloads only (after an upload test)") { go(.download) }
                }
                if let problem = run.problem { Text(problem).foregroundStyle(.red) }
            } header: {
                Text("Test")
            } footer: {
                Text("Uploads send random bytes, encrypted, to \(serverText) as throwaway transfers that expire in an hour. Everything uses mobile data if you are not on Wi-Fi.")
            }
            if !run.results.isEmpty {
                Section("Speed") {
                    Chart(run.results) { result in
                        BarMark(x: .value("Mbit/s", result.mbps), y: .value("Test", result.name))
                            .foregroundStyle(by: .value("Kind", result.kind))
                            .annotation(position: .trailing) {
                                Text(String(format: "%.1f", result.mbps)).font(.caption2.monospacedDigit())
                            }
                    }
                    .chartLegend(.hidden)
                    .frame(height: CGFloat(run.results.count) * 34 + 30)
                }
            }
            if !run.timings.isEmpty {
                Section {
                    Chart {
                        ForEach(run.timings) { timing in
                            ForEach(phases(of: timing), id: \.0) { item in
                                BarMark(x: .value("ms", item.1), y: .value("Request", timing.name))
                                    .foregroundStyle(by: .value("Phase", item.0))
                            }
                        }
                    }
                    .chartForegroundStyleScale(domain: Self.phases)
                    .chartLegend(position: .top)
                    .frame(height: CGFloat(run.timings.count) * 26 + 60)
                } header: {
                    Text("Where the time goes, per request (ms)")
                } footer: {
                    Text("dns: finding the server; tcp and tls: the handshake; send: our bytes going up; wait: the server or S3 thinking; receive: bytes coming down.")
                }
            }
            if !run.events.isEmpty {
                Section("Latest") {
                    LabLogList(events: Array(run.events.suffix(6).reversed()))
                    NavigationLink {
                        LabLogScreen(title: "POC 9 log") { run.events }
                    } label: {
                        Label("The whole log (\(run.events.count) lines)", systemImage: "list.bullet.rectangle")
                    }
                }
            }
        }
        .navigationTitle("POC 9")
    }

    private func phases(of timing: LabTiming) -> [(String, Int)] {
        [("dns", timing.dnsMs), ("tcp", timing.connectMs), ("tls", timing.tlsMs), ("send", timing.sendMs),
         ("wait", timing.waitMs), ("receive", timing.receiveMs)]
    }

    private func go(_ which: LabSpeedRun.Which) {
        guard let server = URL(string: serverText), let token = shelf.token else {
            run.problem = "Add the access key for the server in Settings first."
            return
        }
        run.start(which, server: server, token: token)
    }
}
