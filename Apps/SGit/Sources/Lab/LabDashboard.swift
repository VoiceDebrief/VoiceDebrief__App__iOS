import Charts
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
    /// True once the transfer has finished well.
    var finished: Bool { get }
    /// True while it runs (the speed line samples only then).
    var active: Bool { get }
    /// Tries the waiting parts again now.
    func retryNow()
    /// The transfer's speed once a second, from its start.
    var speedLog: LabSpeedLog { get }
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
    var finished: Bool { phase == .done }
    var active: Bool { running }
    var headline: String {
        switch phase {
        case .idle: "Ready"
        case .preparing: "Preparing"
        case .sending: retryAt != nil ? "Waiting to try again" : "Sending \(fileName)"
        case .completing: "Putting the parts together"
        case .done: fileName
        case .failed: "Stopped by a problem"
        case .stopped: "Stopped"
        }
    }
}

/// The big picture of a transfer (cl-1.design's spec, Site__Agent__Design site/factory/dinis-cruz/cl-1/design/jobs/
/// sgit-poc2-dashboard/, 9 Dec 2026): percentage, one composition bar in parts, the last two minutes of speed as a line,
/// time tiles, the retry line, and every part as a square coloured by attempts.
struct LabTransferDashboard<Run: LabTransferShowing & Observable>: View {
    let run: Run
    @State private var selected: LabPart?
    @State private var tick = 0
    /// The speed line's window: the last two minutes, or the whole transfer.
    @AppStorage("lab.speed.whole") private var whole = false
    /// The clock's fixed start. `.periodic(from: .now, ...)` made a new schedule on every redraw, so the clock fired at
    /// once; with the speed sampled into state on each tick, that was a loop that froze the app on "Encrypt and send"
    /// from v0.1.166 to v0.1.181 (found 12 Dec 2026 by a screen test with a simulated send).
    @State private var clockStart = Date()
    /// Time left and the clock time it will be done, from a smoothed speed, refreshed every 5 s (the owner asked that
    /// they do not change every second, 12 Dec 2026).
    @State private var smoothMbps: Double?
    @State private var shownLeft: TimeInterval?
    @State private var shownDoneAt: Date?

    var body: some View {
        TimelineView(.periodic(from: clockStart, by: 1)) { context in
            VStack(alignment: .leading, spacing: 10) {
                headlineRow
                LabCompositionBar(parts: run.parts)
                countLine
                speedRow
                timeTiles
                if let at = run.retryAt { retryLine(at) }
                if !run.parts.isEmpty {
                    LabPartsGrid(parts: run.parts, dim: Int(context.date.timeIntervalSince1970) % 2 == 1) { selected = $0 }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(LabPartLook.summary(run.parts))
                    LabPartsLegend()
                }
                if let last = run.lastLine {
                    // Room for two lines always, so the card does not move when the line wraps (the owner, 12 Dec 2026).
                    Text(last).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                }
            }
            .padding(.vertical, 4)
        }
        // The speed is sampled by its own once-a-second loop, never from the clock's redraws.
        .task(id: run.active) {
            // A new transfer starts its estimate from nothing (the last one's speed is not carried over).
            if run.active { tick = 0; smoothMbps = nil; shownLeft = nil; shownDoneAt = nil }
            while run.active, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                sample(Date())
            }
        }
        .sheet(item: $selected) { part in
            LabPartSheet(number: part.number, parts: { run.parts }) { run.retryNow() }
                .presentationDetents([.medium])
        }
    }

    private func sample(_ date: Date) {
        guard run.active, !run.parts.isEmpty else { return }
        tick += 1
        // An exponentially weighted speed (about the last 20 s count most), kept from the live one; the time left is
        // worked out from it and shown anew only every fifth second.
        if run.liveMbps > 0.01 {
            smoothMbps = smoothMbps.map { $0 * 0.9 + run.liveMbps * 0.1 } ?? run.liveMbps
        }
        if tick % 5 == 1 || shownLeft == nil {
            shownLeft = LabTransferEstimate.secondsLeft(total: run.totalBytes, moved: run.movedBytes, mbps: smoothMbps)
            shownDoneAt = shownLeft.map { date.addingTimeInterval($0) }
        }
    }

    private var headlineRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            // One layout whatever the name's length: switching between side by side and stacked made the card jump
            // when sending started and ended. A long name is shortened in the middle instead.
            HStack(alignment: .firstTextBaseline) {
                headline
                Spacer(minLength: 8)
                percent.layoutPriority(1)
            }
            Text("\(LabFormat.bytes(run.movedBytes)) of \(LabFormat.bytes(run.totalBytes))")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var headline: some View { Text(run.headline).font(.headline).lineLimit(1).truncationMode(.middle) }

    @ViewBuilder private var percent: some View {
        if run.finished {
            Label(run.doneWord.capitalized, systemImage: "checkmark.circle.fill")
                .font(.title2.bold())
                .labelStyle(LabStatusLabelStyle(colour: LabPartLook.good))
        } else {
            Text(String(format: "%.0f%%", run.fraction * 100))
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
        }
    }

    private var countLine: some View {
        ViewThatFits(in: .horizontal) {
            countRow
            Text(countWords).font(.footnote.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var countWords: String {
        let toDo = max(0, run.parts.count - run.doneParts - run.movingParts - run.waitingParts)
        var items = ["\(run.doneParts) \(run.doneWord)", "\(run.movingParts) moving"]
        if run.waitingParts > 0 { items.append("\(run.waitingParts) waiting") }
        items.append("\(toDo) to do")
        return items.joined(separator: " · ")
    }

    private var countRow: some View {
        let toDo = max(0, run.parts.count - run.doneParts - run.movingParts - run.waitingParts)
        return HStack(spacing: 4) {
            count(run.doneParts, run.doneWord)
            dot
            count(run.movingParts, "moving")
            if run.waitingParts > 0 {
                dot
                Image(systemName: "pause.circle.fill").foregroundStyle(LabPartLook.critical)
                count(run.waitingParts, "waiting")
            }
            dot
            count(toDo, "to do")
        }
        .font(.footnote.monospacedDigit())
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var dot: some View { Text("·").foregroundStyle(.secondary) }

    private func count(_ value: Int, _ word: String) -> some View {
        (Text("\(value) ").fontWeight(.semibold).foregroundStyle(.primary) + Text(word).foregroundStyle(.secondary))
    }

    private var speedRow: some View {
        HStack(alignment: .center, spacing: 12) {
            speedLine
            VStack(alignment: .leading, spacing: 2) {
                if run.parts.isEmpty {
                    Text("Preparing").font(.callout.weight(.semibold))
                } else {
                    Text(LabStats.speed(run.liveMbps)).font(.title.bold().monospacedDigit())
                    Text("Mbit/s now").font(.caption).foregroundStyle(.secondary)
                    Text("avg \(LabStats.speed(run.averageMbps))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, alignment: .leading)
        }
    }

    /// The last two minutes of speed. Drawn only from two points, on a fixed two-minute time axis: a time axis of
    /// one point has no width, the likely cause of the freeze on send in v0.1.166 (11 Dec 2026).
    @ViewBuilder private var speedLine: some View {
        let points = LabSpeedLog.shown(run.speedLog.points, whole: whole)
        VStack(alignment: .leading, spacing: 4) {
            if points.count >= 2, let first = points.first?.date, let last = points.last?.date {
                let start = whole ? first : max(first, last.addingTimeInterval(-120))
                let top = max(1, points.map(\.mbps).max() ?? 0, run.averageMbps) * 1.1
                Chart {
                    ForEach(points) { point in
                        AreaMark(x: .value("Time", point.date), y: .value("Mbit/s", point.mbps),
                                 series: .value("Stretch", point.stretch), stacking: .unstacked)
                            .foregroundStyle(LabSeries.accent.opacity(0.18))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", point.date), y: .value("Mbit/s", point.mbps), series: .value("Stretch", point.stretch))
                            .foregroundStyle(LabSeries.accent)
                            .lineStyle(StrokeStyle(lineWidth: whole ? 1.5 : 2))
                            .interpolationMethod(.monotone)
                    }
                    if run.averageMbps > 0 {
                        RuleMark(y: .value("Average", run.averageMbps))
                            .foregroundStyle(Color.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartXScale(domain: start...max(last, start.addingTimeInterval(1)))
                .chartYScale(domain: 0...top)
                .frame(height: 56)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(format: "Speed now %.1f megabits per second, average %.1f", run.liveMbps, run.averageMbps))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: 56)
                    .overlay { Text("Speed shows here once parts move").font(.caption2).foregroundStyle(.secondary) }
                    .accessibilityHidden(true)
            }
            Picker("Speed line", selection: $whole) {
                Text("Last 2 min").tag(false)
                Text("Whole transfer").tag(true)
            }
            .pickerStyle(.segmented)
            .controlSize(.mini)
        }
    }

    @ViewBuilder private var timeTiles: some View {
        if run.finished {
            let retried = run.parts.filter { $0.attempts > 1 }.count
            HStack(spacing: 8) {
                tile(LabFormat.clock(run.elapsed), "took")
                tile(LabStats.speed(run.averageMbps), "Mbit/s average")
                tile("\(retried)", retried == 1 ? "part retried" : "parts retried")
            }
        } else {
            runningTiles
        }
    }

    private var runningTiles: some View {
        let left = shownLeft
        let third: (String, String) = run.finished
            ? (LabFormat.clock(run.elapsed), "took")
            : (shownDoneAt.map { $0.formatted(.dateTime.hour().minute()) } ?? "–", "done at")
        return HStack(spacing: 8) {
            tile(LabFormat.clock(run.elapsed), "elapsed")
            tile(left.map(LabFormat.clock) ?? "–", "left")
            tile(third.0, third.1)
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            // One size and one layout always: shrinking to fit, and switching between a row and a stack, made the
            // numbers change size and the card move (the owner, 12 Dec 2026).
            Text(value).font(.callout.weight(.semibold).monospacedDigit()).lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func retryLine(_ at: Date) -> some View {
        HStack {
            Label {
                Text("Trying \(run.waitingParts) waiting part\(run.waitingParts == 1 ? "" : "s") again in \(max(0, Int(at.timeIntervalSinceNow))) s")
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "arrow.clockwise").foregroundStyle(LabPartLook.critical)
            }
            .font(.caption)
            Spacer()
            Button("Try now") { run.retryNow() }
                .buttonStyle(.bordered).controlSize(.small)
                .frame(minWidth: 44, minHeight: 44)
        }
    }
}

struct LabSpeedPoint: Identifiable {
    let date: Date
    let mbps: Double
    /// Points in one stretch are joined; a new stretch starts after a gap (the app was away).
    var stretch = 0
    var id: Date { date }
}

/// An icon in a status colour beside words in the text colour.
struct LabStatusLabelStyle: LabelStyle {
    let colour: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(colour)
            configuration.title
        }
    }
}

/// One bar in part counts: sent, moving, waiting (striped), to do.
struct LabCompositionBar: View {
    let parts: [LabPart]

    var body: some View {
        let sent = parts.filter { $0.state == .sent }.count
        let moving = parts.filter { $0.state == .sending }.count
        let waiting = parts.filter { $0.state == .held }.count
        let total = max(parts.count, 1)
        let toDo = max(0, parts.count - sent - moving - waiting)
        GeometryReader { geometry in
            let unit = geometry.size.width / CGFloat(total)
            HStack(spacing: 1) {
                if sent > 0 { Rectangle().fill(LabSeries.accent).frame(width: max(0, unit * CGFloat(sent) - 1)) }
                if moving > 0 { Rectangle().fill(LabSeries.accent.opacity(0.45)).frame(width: max(0, unit * CGFloat(moving) - 1)) }
                if waiting > 0 {
                    LabStripes(colour: LabPartLook.critical).frame(width: max(0, unit * CGFloat(waiting) - 1))
                }
                if toDo > 0 || parts.isEmpty { Rectangle().fill(Color(.tertiarySystemFill)) }
            }
        }
        .frame(height: 14)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityHidden(true)
    }
}

/// Critical with 45° stripes in a darker tone: the only striped state, so waiting never reads as a fourth attempt.
struct LabStripes: View {
    let colour: Color

    var body: some View {
        Canvas { context, size in
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
                  size.width < 10_000, size.height < 10_000 else { return }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colour))
            var stripes = Path()
            let step: CGFloat = 5
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += step
            }
            context.stroke(stripes, with: .color(.black.opacity(0.3)), lineWidth: 1.5)
        }
    }
}

/// How a part is drawn: the colour says how many attempts it took, the fill how much of it has moved.
enum LabPartLook {
    static let good = Color(dsHex: 0x0AAC23)
    static let warning = Color(dsHex: 0xFBB315)
    static let serious = Color(dsHex: 0xF18A59)
    static let critical = Color(dsHex: 0xDC3C3D)

    static func colour(_ part: LabPart) -> Color {
        switch part.state {
        case .waiting, .failed, .encrypting, .ready: Color(.tertiarySystemFill)
        case .held: critical
        case .sending, .sent: attempts(part.attempts)
        }
    }

    /// Good on the first attempt, then warning, serious and critical as it takes more.
    static func attempts(_ count: Int) -> Color {
        switch count {
        case ...1: good
        case 2: warning
        case 3: serious
        default: critical
        }
    }

    static func fill(_ part: LabPart) -> Double {
        switch part.state {
        case .sent, .held: 1
        case .sending: part.bytes > 0 ? min(1, Double(part.sentBytes) / Double(part.bytes)) : 0
        default: 0
        }
    }

    /// "100 parts: 62 sent, 4 moving, 2 waiting; 9 needed a second try, 2 a third".
    static func summary(_ parts: [LabPart]) -> String {
        let sent = parts.filter { $0.state == .sent }.count
        let moving = parts.filter { $0.state == .sending }.count
        let waiting = parts.filter { $0.state == .held }.count
        let second = parts.filter { $0.attempts == 2 }.count
        let third = parts.filter { $0.attempts == 3 }.count
        let more = parts.filter { $0.attempts >= 4 }.count
        var text = "\(parts.count) parts: \(sent) done, \(moving) moving, \(waiting) waiting"
        let tries = [(second, "a second try"), (third, "a third"), (more, "four or more")].filter { $0.0 > 0 }
        if !tries.isEmpty { text += "; " + tries.map { "\($0.0) needed \($0.1)" }.joined(separator: ", ") }
        return text
    }
}

/// One square per part, filling from the bottom as its bytes move. Tap one for its detail.
struct LabPartsGrid: View {
    let parts: [LabPart]
    /// Moving squares dim together on this beat (driven by the dashboard's one-second clock).
    var dim = false
    var tapped: ((LabPart) -> Void)? = nil

    var body: some View {
        let size: CGFloat = parts.count > 400 ? 10 : parts.count > 150 ? 14 : 20
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size + 4), spacing: 3)], spacing: 3) {
            ForEach(parts) { part in
                LabPartSquare(part: part, size: size, dim: dim)
                    .onTapGesture { tapped?(part) }
                    .accessibilityLabel("Part \(part.number), \(part.state.rawValue), \(part.attempts) attempts")
            }
        }
        .padding(.vertical, 2)
    }
}

struct LabPartSquare: View {
    let part: LabPart
    let size: CGFloat
    var dim = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colour = LabPartLook.colour(part)
        let fill = LabPartLook.fill(part)
        let filled = part.state == .sending || part.state == .sent || part.state == .held
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3).fill(Color(.tertiarySystemFill))
            if part.state == .held {
                LabStripes(colour: colour).clipShape(RoundedRectangle(cornerRadius: 3))
            } else if filled {
                RoundedRectangle(cornerRadius: 3)
                    .fill(colour)
                    .frame(height: max(2, size * fill))
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: fill)
            }
        }
        .frame(height: size)
        .overlay {
            if part.state == .sending {
                RoundedRectangle(cornerRadius: 3).strokeBorder(colour, lineWidth: 1.5)
            } else if part.state == .ready || part.state == .encrypting {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.secondary, lineWidth: 1.5)
            } else if filled && scheme == .light {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.black.opacity(0.18), lineWidth: 1)
            }
        }
        .opacity(part.state == .sending && dim && !reduceMotion ? 0.65 : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: dim)
    }
}

struct LabPartsLegend: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), alignment: .leading)], alignment: .leading, spacing: 4) {
            key(AnyView(RoundedRectangle(cornerRadius: 2).fill(Color(.tertiarySystemFill))), "to do")
            key(swatch(LabPartLook.good), "1st try")
            key(swatch(LabPartLook.warning), "2nd")
            key(swatch(LabPartLook.serious), "3rd")
            key(swatch(LabPartLook.critical), "4th+")
            key(AnyView(LabStripes(colour: LabPartLook.critical).clipShape(RoundedRectangle(cornerRadius: 2))), "waiting")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func swatch(_ colour: Color) -> AnyView {
        AnyView(RoundedRectangle(cornerRadius: 2).fill(colour)
            .overlay { if scheme == .light { RoundedRectangle(cornerRadius: 2).strokeBorder(Color.black.opacity(0.18), lineWidth: 1) } })
    }

    private func key(_ mark: AnyView, _ text: String) -> some View {
        HStack(spacing: 4) {
            mark.frame(width: 9, height: 9)
            Text(text)
        }
    }
}

/// One part in detail, kept current while it moves.
struct LabPartSheet: View {
    let number: Int
    let parts: () -> [LabPart]
    let retry: () -> Void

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
                                retry()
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

enum LabTransferEstimate {
    /// Seconds left to move what remains at `mbps`, or nil when nothing is moving or all has moved.
    static func secondsLeft(total: Int, moved: Int, mbps: Double?) -> TimeInterval? {
        guard let mbps, mbps > 0.01, total > moved else { return nil }
        return Double(total - moved) * 8 / (mbps * 1_000_000)
    }
}

/// A transfer's speed, once a second, from its start to its end: owned by the run, not the screen, so it starts empty
/// with each transfer, goes on when the screen is closed, and is kept with the transfer (the owner, 12 Dec 2026).
@MainActor
@Observable
final class LabSpeedLog {
    private(set) var points: [LabSpeedPoint] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Starts a new log, reading the speed every second until `read` answers nil.
    func start(_ read: @escaping @MainActor () -> Double?) {
        task?.cancel()
        points = []
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let value = read() else { return }
                self?.add(value, at: Date())
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// A gap of more than 3 s (the app was away) starts a new stretch, so no line is drawn where nothing was measured.
    func add(_ mbps: Double, at date: Date) {
        var stretch = points.last?.stretch ?? 0
        if let last = points.last, date.timeIntervalSince(last.date) > 3 { stretch += 1 }
        points.append(LabSpeedPoint(date: date, mbps: mbps, stretch: stretch))
    }

    /// For the journal: seconds from the first point and Mbit/s, one decimal each.
    var compact: [[Double]] {
        guard let first = points.first?.date else { return [] }
        return points.map { [($0.date.timeIntervalSince(first) * 10).rounded() / 10, ($0.mbps * 10).rounded() / 10] }
    }

    /// The points to draw: the last two minutes, or the whole transfer in at most `limit` points (averaged in buckets
    /// that never join two stretches).
    static func shown(_ points: [LabSpeedPoint], whole: Bool, limit: Int = 240) -> [LabSpeedPoint] {
        guard let last = points.last?.date else { return [] }
        if !whole { return points.filter { last.timeIntervalSince($0.date) <= 120 } }
        guard points.count > limit else { return points }
        let size = Int((Double(points.count) / Double(limit)).rounded(.up))
        var out: [LabSpeedPoint] = []
        var bucket: [LabSpeedPoint] = []
        func flush() {
            guard let head = bucket.first else { return }
            var total = 0.0
            for point in bucket { total += point.mbps }
            out.append(LabSpeedPoint(date: head.date, mbps: total / Double(bucket.count), stretch: head.stretch))
            bucket = []
        }
        for point in points {
            if let head = bucket.first, bucket.count >= size || head.stretch != point.stretch { flush() }
            bucket.append(point)
        }
        flush()
        return out
    }
}
