import SwiftUI

/// What the dashboard needs from an upload or a download, so both look and read the same.
@MainActor
protocol LabTransferShowing: AnyObject {
    var parts: [LabPart] { get }
    var totalBytes: Int { get }
    var movedBytes: Int { get }
    var liveMbps: Double { get }
    var averageMbps: Double { get }
    var elapsed: TimeInterval { get }
    var headline: String { get }
    var retryAt: Date? { get }
    var lastLine: String? { get }
    /// "sent" for an upload, "received" for a download.
    var doneWord: String { get }
}

extension LabTransferShowing {
    var doneParts: Int { parts.filter { $0.state == .sent }.count }
    var movingParts: Int { parts.filter { $0.state == .sending }.count }
    var waitingParts: Int { parts.filter { $0.state == .held }.count }
    var fraction: Double { totalBytes > 0 ? min(1, Double(movedBytes) / Double(totalBytes)) : 0 }
    var retriedParts: Int { parts.filter { $0.attempts > 1 }.count }

    /// Time left at the speed of the last ten seconds, or nil when nothing is moving.
    var secondsLeft: TimeInterval? {
        guard liveMbps > 0.01, totalBytes > movedBytes else { return nil }
        return Double(totalBytes - movedBytes) * 8 / (liveMbps * 1_000_000)
    }
}

extension LabUploadRun: LabTransferShowing {
    var totalBytes: Int { ciphertextBytes }
    var averageMbps: Double { mbps }
    var lastLine: String? { events.last?.text }
    var doneWord: String { "sent" }
    var headline: String {
        switch phase {
        case .idle: "Ready"
        case .preparing: "Preparing"
        case .sending: retryAt != nil ? "Waiting to try again" : "Sending \(fileName)"
        case .completing: "Putting the parts together"
        case .done: "Sent"
        case .failed: "Stopped by a problem"
        case .stopped: "Stopped"
        }
    }
}

/// The big picture of a transfer: percentage, bar, parts, speed, time left, and every part as a square.
struct LabTransferDashboard<Run: LabTransferShowing & Observable>: View {
    let run: Run
    @State private var selected: LabPart?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(run.headline).font(.headline).lineLimit(1)
                    Spacer()
                    Text(String(format: "%.0f%%", run.fraction * 100))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                }
                ProgressView(value: run.fraction).tint(run.waitingParts > 0 ? .orange : .accentColor)
                Text("\(LabFormat.bytes(run.movedBytes)) of \(LabFormat.bytes(run.totalBytes))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    tile("\(run.doneParts)/\(run.parts.count)", "parts \(run.doneWord)", .green)
                    tile("\(run.movingParts)", "moving", .blue)
                    tile("\(run.waitingParts)", "waiting", run.waitingParts > 0 ? .red : .secondary)
                    tile("\(max(0, run.parts.count - run.doneParts))", "missing", .secondary)
                }
                HStack(spacing: 8) {
                    tile(String(format: "%.1f", run.liveMbps), "Mbit/s now", .primary)
                    tile(String(format: "%.1f", run.averageMbps), "Mbit/s average", .primary)
                    tile(LabFormat.clock(run.elapsed), "elapsed", .primary)
                    tile(run.secondsLeft.map(LabFormat.clock) ?? "–", "left", .primary)
                }
                if let at = run.retryAt {
                    Label("Trying the waiting parts again in \(max(0, Int(at.timeIntervalSinceNow))) s", systemImage: "arrow.clockwise")
                        .font(.caption).foregroundStyle(.orange)
                }
                if !run.parts.isEmpty {
                    LabPartsGrid(parts: run.parts) { selected = $0 }
                    LabPartsLegend()
                }
                if let last = run.lastLine {
                    Text(last).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.vertical, 4)
        }
        .sheet(item: $selected) { part in
            LabPartSheet(number: part.number, parts: { run.parts })
                .presentationDetents([.medium])
        }
    }

    private func tile(_ value: String, _ label: String, _ colour: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(colour).lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// How a part is drawn: the colour says how many attempts it took, the fill how much of it has moved.
enum LabPartLook {
    static func colour(_ part: LabPart) -> Color {
        switch part.state {
        case .waiting, .failed: .gray.opacity(0.25)
        case .encrypting, .ready: .gray.opacity(0.5)
        case .held: .red
        case .sending, .sent: attempts(part.attempts)
        }
    }

    /// Green on the first attempt, then yellow, orange and red as it takes more.
    static func attempts(_ count: Int) -> Color {
        switch count {
        case ...1: .green
        case 2: .yellow
        case 3: .orange
        default: .red
        }
    }

    static func fill(_ part: LabPart) -> Double {
        switch part.state {
        case .sent, .held: 1
        case .sending: part.bytes > 0 ? min(1, Double(part.sentBytes) / Double(part.bytes)) : 0
        default: 0
        }
    }
}

/// One square per part, filling from the bottom as its bytes move. Tap one for its detail.
struct LabPartsGrid: View {
    let parts: [LabPart]
    var tapped: ((LabPart) -> Void)? = nil

    var body: some View {
        let size: CGFloat = parts.count > 400 ? 10 : parts.count > 150 ? 14 : 20
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size + 4), spacing: 3)], spacing: 3) {
            ForEach(parts) { part in
                square(part, size: size)
                    .onTapGesture { tapped?(part) }
                    .accessibilityLabel("Part \(part.number), \(part.state.rawValue), \(part.attempts) attempts")
            }
        }
        .padding(.vertical, 2)
    }

    private func square(_ part: LabPart, size: CGFloat) -> some View {
        let colour = LabPartLook.colour(part)
        let fill = LabPartLook.fill(part)
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.18))
            if part.state == .sending || part.state == .sent || part.state == .held {
                RoundedRectangle(cornerRadius: 3)
                    .fill(colour.opacity(part.state == .sent ? 1 : 0.85))
                    .frame(height: max(2, size * fill))
            } else if part.state == .ready || part.state == .encrypting {
                RoundedRectangle(cornerRadius: 3).strokeBorder(colour, lineWidth: 1.5)
            }
        }
        .frame(height: size)
        .overlay {
            if part.state == .sending {
                RoundedRectangle(cornerRadius: 3).strokeBorder(colour, lineWidth: 1.5)
            }
        }
    }
}

struct LabPartsLegend: View {
    var body: some View {
        HStack(spacing: 10) {
            key(.gray.opacity(0.3), "to do")
            key(.green, "1st try")
            key(.yellow, "2nd")
            key(.orange, "3rd")
            key(.red, "4+ or waiting")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func key(_ colour: Color, _ text: String) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 9, height: 9)
            Text(text)
        }
    }
}

/// One part in detail, kept current while it moves.
struct LabPartSheet: View {
    let number: Int
    let parts: () -> [LabPart]
    @State private var upload = LabUploadRun.shared
    @State private var download = LabDownloadRun.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let part = parts().first { $0.number == number }
            NavigationStack {
                List {
                    if let part {
                        LabValue(name: "State", value: part.state.rawValue)
                        LabValue(name: "Attempts", value: "\(part.attempts)")
                        LabValue(name: "Size", value: LabFormat.bytes(part.bytes))
                        if part.state == .sending {
                            ProgressView(value: LabPartLook.fill(part))
                            LabValue(name: "Moved", value: LabFormat.bytes(part.sentBytes))
                        }
                        if part.ms > 0 {
                            LabValue(name: "Time", value: "\(part.ms) ms, \(String(format: "%.1f", part.mbps)) Mbit/s")
                        }
                        if !part.sha256.isEmpty { Text("sha256 \(part.sha256)").font(.caption2.monospaced()).textSelection(.enabled) }
                        if !part.etag.isEmpty { Text("ETag \(part.etag)").font(.caption2.monospaced()).textSelection(.enabled) }
                        if part.state == .held {
                            Button {
                                upload.retryNow()
                                download.retryNow()
                            } label: {
                                Label("Try the waiting parts again now", systemImage: "arrow.clockwise")
                            }
                        }
                    } else {
                        Text("No such part").foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("Part \(number)")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

extension LabFormat {
    /// 0:42, 12:05 or 1:02:05.
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        let h = whole / 3600, m = whole % 3600 / 60, s = whole % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
