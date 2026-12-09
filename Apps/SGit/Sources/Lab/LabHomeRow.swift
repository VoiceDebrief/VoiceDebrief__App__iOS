import SwiftUI

// The "Large file lab" row on the Vaults home screen, from cl-1.design's spec (Site__Agent__Design,
// site/factory/dinis-cruz/cl-1/design/jobs/sgit-lab-row/, 9 Dec 2026): drawn like its siblings, with a live mini
// parts grid for a thumbnail and a line that says what the lab is doing. This launch only; nothing new is stored.

/// What the row says, worked out from the shared runs. First match wins.
@MainActor
enum LabHomeState {
    case running(verb: String, file: String, fraction: Double, waiting: Int)
    case stopped(what: String, fraction: Double)
    case finished(text: String)
    case tested(text: String)
    case idle

    static func now(upload: LabUploadRun = .shared, download: LabDownloadRun = .shared,
                    speed: LabSpeedRun = .shared) -> LabHomeState {
        if upload.running {
            return .running(verb: "Sending", file: upload.fileName, fraction: upload.fraction, waiting: upload.waitingParts)
        }
        if download.running {
            return .running(verb: "Receiving", file: download.output?.lastPathComponent ?? "a file",
                            fraction: download.fraction, waiting: download.waitingParts)
        }
        if upload.phase == .failed || upload.phase == .stopped {
            return .stopped(what: "Upload", fraction: upload.fraction)
        }
        if download.phase == .failed || download.phase == .stopped {
            return .stopped(what: "Download", fraction: download.fraction)
        }
        if upload.phase == .done {
            return .finished(text: "Sent \(upload.fileName), \(LabFormat.bytes(upload.fileBytes)) in \(LabFormat.clock(upload.elapsed))")
        }
        if download.phase == .done, let output = download.output {
            return .finished(text: "Received \(output.lastPathComponent), \(LabFormat.bytes(download.totalBytes)) in \(LabFormat.clock(download.elapsed))")
        }
        if let text = testLine(speed) { return .tested(text: text) }
        return .idle
    }

    /// "Last test: 72.8 Mbit/s up, 121.9 down (10 MiB, 4 in parallel)".
    static func testLine(_ speed: LabSpeedRun) -> String? {
        guard let last = speed.samples.last else { return nil }
        let size = last.sizeMiB
        let up = LabStats.median(speed.samples.filter { $0.kind == "upload" && $0.mode == "4 in parallel" && $0.sizeMiB == size }.map(\.mbps))
        let down = LabStats.median(speed.samples.filter { $0.kind == "download" && $0.mode == "4 ranges" && $0.sizeMiB == size }.map(\.mbps))
        guard up != nil || down != nil else { return nil }
        let upText = up.map { "\(LabStats.speed($0)) Mbit/s up" } ?? "up not measured"
        let downText = down.map { "\(LabStats.speed($0)) down" } ?? "down not measured"
        return "Last test: \(upText), \(downText) (\(size) MiB, split in 4)"
    }
}

struct LabHomeRow: View {
    var body: some View {
        // No clock: the runs are observable, so the row redraws only when what it shows changes.
        let state = LabHomeState.now()
        SGSectionRow(section: .lab, thumb: AnyView(LabThumb(parts: Self.parts())), detail: AnyView(LabHomeLine(state: state)))
            .accessibilityLabel(Self.spoken(state))
    }

    /// The running transfer's parts, else the last one's, else none.
    static func parts() -> [LabPart] {
        let upload = LabUploadRun.shared, download = LabDownloadRun.shared
        if upload.running { return upload.parts }
        if download.running { return download.parts }
        if upload.phase != .idle, !upload.parts.isEmpty { return upload.parts }
        if download.phase != .idle { return download.parts }
        return []
    }

    static func spoken(_ state: LabHomeState) -> String {
        switch state {
        case .running(let verb, let file, let fraction, let waiting):
            return "Large file lab. \(verb) \(file), \(Int(fraction * 100)) percent\(waiting > 0 ? ", \(waiting) parts waiting" : "")."
        case .stopped(let what, let fraction):
            return "Large file lab. \(what) stopped at \(Int(fraction * 100)) percent."
        case .finished(let text), .tested(let text):
            return "Large file lab. \(text)."
        case .idle:
            return "Large file lab. \(SGSection.lab.line)."
        }
    }
}

/// The line under the title: words carry the meaning, icons repeat it.
struct LabHomeLine: View {
    let state: LabHomeState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch state {
            case .running(let verb, let file, let fraction, let waiting):
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Text("\(verb) \(file) · \(Int(fraction * 100))%").lineLimit(1).truncationMode(.middle)
                        waitingItem(waiting)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(verb) \(file) · \(Int(fraction * 100))%").lineLimit(2).truncationMode(.middle)
                        HStack(spacing: 4) { waitingItem(waiting) }
                    }
                }
                ProgressView(value: fraction).tint(LabSeries.accent).scaleEffect(x: 1, y: 0.75, anchor: .center)
            case .stopped(let what, let fraction):
                Label {
                    Text("\(what) stopped at \(Int(fraction * 100))%: tap to see why")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(LabPartLook.critical)
                }
            case .finished(let text):
                Label {
                    Text(text)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(LabPartLook.good)
                }
            case .tested(let text):
                Text(text)
            case .idle:
                Text(SGSection.lab.line)
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func waitingItem(_ waiting: Int) -> some View {
        if waiting > 0 {
            Image(systemName: "pause.circle.fill").foregroundStyle(LabPartLook.critical)
            Text("\(waiting) waiting")
        }
    }
}

/// The parts grid in miniature: 6 × 4 cells of 9 pt. Parts are bucketed into the 24 cells in order; each cell fills by
/// its share sent, in the colour of the most attempts in it. Before any transfer, a fixed pattern.
struct LabThumb: View {
    let parts: [LabPart]

    struct Cell: Identifiable {
        let id: Int
        let fill: Double
        let attempts: Int
        let waiting: Bool
    }

    static func cells(_ parts: [LabPart]) -> [Cell] {
        guard !parts.isEmpty else {
            return (0..<24).map { Cell(id: $0, fill: $0 < 16 ? 1 : 0, attempts: 1, waiting: false) }
        }
        return (0..<24).map { index in
            let from = index * parts.count / 24
            let to = max(from + 1, (index + 1) * parts.count / 24)
            let bucket = parts[min(from, parts.count - 1)..<min(to, parts.count)]
            let done = bucket.reduce(0.0) { $0 + LabPartLook.fill($1) * ($1.state == .held ? 0 : 1) }
            return Cell(id: index, fill: bucket.isEmpty ? 0 : done / Double(bucket.count),
                        attempts: bucket.map(\.attempts).max() ?? 1, waiting: bucket.contains { $0.state == .held })
        }
    }

    var body: some View {
        let cells = Self.cells(parts)
        ZStack {
            Color(.tertiarySystemFill)
            Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                ForEach(0..<4, id: \.self) { row in
                    GridRow {
                        ForEach(0..<6, id: \.self) { column in
                            square(cells[row * 6 + column])
                        }
                    }
                }
            }
        }
    }

    private func square(_ cell: Cell) -> some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2).fill(Color(.systemBackground).opacity(0.6))
            if cell.waiting {
                LabStripes(colour: LabPartLook.critical).clipShape(RoundedRectangle(cornerRadius: 2))
            } else if cell.fill > 0 {
                RoundedRectangle(cornerRadius: 2).fill(LabPartLook.attempts(cell.attempts)).frame(height: 9 * cell.fill)
            }
        }
        .frame(width: 9, height: 9)
    }
}
