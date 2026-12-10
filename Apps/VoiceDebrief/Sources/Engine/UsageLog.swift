import Foundation
import Observation
import SwiftUI

/// What happens in the app, kept on this device: every screen opened and for how long, and the main
/// actions (the owner's request, 14 November 2026: "capture every single thing that happens on the app,
/// a metric for every page ... and an option to send it to you"). Never the words of a note, a name
/// or a key: screen ids, action ids and times only.
@MainActor
@Observable
final class UsageLog {
    static let shared = UsageLog()
    static let limit = 5000

    struct Event: Codable, Equatable, Sendable {
        let at: Date
        let kind: String        // "screen" or "action"
        let name: String        // "record", "library", "record.start", "note.send" ...
        var seconds: Double?    // for a screen: how long it was open
        /// Facts only (a count, a duration, an error code, "built-in" or "contact"): never a word the person
        /// said or wrote, a name or a key. Absent in logs written before this field existed.
        var detail: String?
    }

    let file: URL
    private(set) var events: [Event] = []

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "usage.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            events = (try? decoder.decode([Event].self, from: data)) ?? []
        }
    }

    func screen(_ name: String, seconds: Double) { append(Event(at: Date(), kind: "screen", name: name, seconds: seconds)) }
    func action(_ name: String, detail: String? = nil) { append(Event(at: Date(), kind: "action", name: name, seconds: nil, detail: detail)) }

    /// An error as facts only: its type, domain and code. Its message is left out, because a message can quote
    /// a file name or a word.
    static func facts(of error: Error) -> String {
        let ns = error as NSError
        return "\(String(describing: type(of: error))) \(ns.domain) \(ns.code)"
    }

    var lastUsed: Date? { events.last?.at }

    /// Per screen: how many times opened and the time spent; per action: how many times.
    var screens: [(name: String, count: Int, seconds: Double)] {
        Dictionary(grouping: events.filter { $0.kind == "screen" }, by: \.name)
            .map { ($0.key, $0.value.count, $0.value.compactMap(\.seconds).reduce(0, +)) }
            .sorted { $0.count > $1.count }
    }
    var actions: [(name: String, count: Int)] {
        Dictionary(grouping: events.filter { $0.kind == "action" }, by: \.name)
            .map { ($0.key, $0.value.count) }
            .sorted { $0.count > $1.count }
    }

    /// The report sent to the developer: the counts and the events, no content.
    func report(app: String, device: String) throws -> Data {
        struct Report: Encodable {
            let app: String; let device: String; let made: Date; let events: [Event]
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Report(app: app, device: device, made: Date(), events: events))
    }

    /// The log as plain text, one line per event with its time, under a header that says which build and device
    /// it came from. This is what "Share logs" hands to the share sheet. Same content rules as `report`.
    func text(app: String, device: String, system: String, made: Date = Date()) -> String {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["VoiceDebrief activity log", "App \(app)", "Device \(device)", "System \(system)",
                     "Made \(stamp.string(from: made))", "Events \(events.count)", "No transcript, note text, audio, name or key is in this log.", ""]
        for event in events {
            var line = "\(stamp.string(from: event.at)) \(event.kind) \(event.name)"
            if let seconds = event.seconds { line += String(format: " %.1fs", seconds) }
            if let detail = event.detail { line += " | \(detail)" }
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func clear() { events = []; writeNow() }

    private var writeScheduled = false

    private func append(_ event: Event) {
        events.append(event)
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
        write()
    }

    /// Writes soon, once for a burst of events (issue 056: a write for every event stalled the main thread, and
    /// the log now takes many more events).
    private func write() {
        guard !writeScheduled else { return }
        writeScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.writeScheduled = false
            self?.writeNow()
        }
    }

    func flush() { writeNow() }

    private func writeNow() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(events).write(to: file, options: .atomic)
    }
}

/// Records how long a screen was open.
private struct Tracked: ViewModifier {
    let name: String
    @State private var since: Date?
    func body(content: Content) -> some View {
        content
            .onAppear { since = Date() }
            .onDisappear {
                if let since { UsageLog.shared.screen(name, seconds: Date().timeIntervalSince(since)) }
                since = nil
            }
    }
}

extension View {
    func tracked(_ screen: String) -> some View { modifier(Tracked(name: screen)) }
}
