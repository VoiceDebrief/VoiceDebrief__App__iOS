import Charts
import SwiftUI

// POC 9's screen, from cl-1.design's spec (Site__Agent__Design, site/factory/dinis-cruz/cl-1/design/jobs/
// sgit-poc9-network-tester/spec.md, 9 Dec 2026): one scroll of cards, Setup, Handshake, Upload, Download, then M-Lab.

/// The six phases of a request, in pipeline order, with fixed colours so a reused row never repaints the others.
enum LabPhase: String, CaseIterable {
    case dns = "DNS", tcp = "TCP", tls = "TLS", send = "Send", wait = "Wait", receive = "Receive"

    var colour: Color {
        switch self {
        case .dns: Color(light: 0x257DE0, dark: 0x338CED)
        case .tcp: Color(light: 0xF47230, dark: 0xE76624)
        case .tls: Color(light: 0x00B894, dark: 0x00A888)
        case .send: Color(light: 0xF2A600, dark: 0xD28E05)
        case .wait: Color(light: 0xEE7FAC, dark: 0xE24D8B)
        case .receive: Color(light: 0x008A17, dark: 0x0AAC23)
        }
    }
}

enum LabSeries {
    static let one = Color(light: 0x257DE0, dark: 0x338CED)
    static let four = Color(light: 0xF47230, dark: 0xE76624)
    /// The accent the spec asks for: system blue fails 4.5:1 on grouped backgrounds.
    static let accent = Color(light: 0x0060DF, dark: 0x4DA3FF)
    static let button = Color(dsHex: 0x0060DF)
}

struct LabSpeedView: View {
    let shelf: VaultShelf
    @State private var run = LabSpeedRun.shared
    @AppStorage("lab.server") private var serverText = "https://dev.send.sgraph.ai"
    @AppStorage("lab.speed.size") private var size = 10
    @AppStorage("lab.speed.repeats") private var repeats = 3
    @State private var consent = false
    @State private var detail: LabTiming?
    @State private var showInfo = false

    private var sizes: [Int] { size == 0 ? [5, 10, 20] : [size] }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                setupCard
                handshakeCard
                LabSpeedCard(kind: "upload", title: "Upload", caption: "One part against four in parallel (timed, then discarded)",
                             modes: ("1 part", "4 in parallel"), laneTitle: "Where the time went", run: run, size: size) { go() }
                LabSpeedCard(kind: "download", title: "Download", caption: "Whole file against four byte ranges",
                             modes: ("Whole file", "4 ranges"), laneTitle: "Where the time went", run: run, size: size) { go() }
                mlabCard
                logCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Network tester")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showInfo = true } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("What is sent")
                ShareLink(item: run.telemetry()) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share the last run as JSON")
            }
        }
        .sheet(item: $detail) { timing in LabHandshakeDetail(timing: timing).presentationDetents([.medium, .large]) }
        .alert("What is sent", isPresented: $showInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Random bytes, encrypted on this phone with a key nobody keeps, sent as throwaway transfers to \(serverText) that expire in an hour, then downloaded back. Nothing from your vaults is sent. On mobile data it uses mobile data.")
        }
    }

    // MARK: Setup

    private var setupCard: some View {
        LabCard(title: "Setup", caption: nil, busy: false) {
            Text(URL(string: serverText)?.host() ?? serverText)
                .font(.subheadline.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Picker("File size", selection: $size) {
                Text("5 MiB").tag(5)
                Text("10 MiB").tag(10)
                Text("20 MiB").tag(20)
                Text("All").tag(0)
            }
            .pickerStyle(.segmented)
            .disabled(run.running)
            Stepper("Repeats \(repeats)", value: $repeats, in: 1...5)
                .disabled(run.running)
            if run.running {
                Button(role: .destructive) { run.stop() } label: {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).tint(.red).controlSize(.large)
                ProgressView(value: run.progress)
                Text(run.step).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Button { go() } label: {
                    Text("Run test").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(LabSeries.button).controlSize(.large)
                .disabled(shelf.token == nil)
            }
            if let stopped = run.stoppedAt {
                Text("Stopped by you at \(stopped).").font(.footnote).foregroundStyle(.secondary)
            }
            if let problem = run.problem, run.problemStage == nil || run.problemStage == "m-lab" || run.problemStage == "" {
                LabErrorRow(text: problem) { go() }
            }
            Text(shelf.token == nil ? "Add the access key for the server in Settings first."
                 : "Test files are random bytes, encrypted on this phone before upload. Nothing from your vaults is sent.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func go() {
        guard let server = URL(string: serverText), let token = shelf.token else { return }
        run.start(sizes: sizes, repeats: repeats, server: server, token: token)
    }

    // MARK: Handshake

    private var handshakeCard: some View {
        LabCard(title: "Handshake", caption: "Time to first byte and where it goes, per request",
                busy: run.running && run.stage == "handshake") {
            if run.handshakes.isEmpty {
                LabNoResults()
            } else {
                let rows = run.handshakes
                LabHandshakeChart(rows: rows) { detail = $0 }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(rows.map(Self.spoken).joined(separator: ". "))
                    .accessibilityHint("Each request is listed in the table below")
                LabPhaseLegend()
                Text("Reused: the connection was already open (no DNS, TCP or TLS). Tap a row for its table.")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                HStack {
                    summary(Self.median(rows.filter { !$0.reused }, [.dns, .tcp, .tls]), "Setup, new connections")
                    summary(Self.median(rows, [.wait]), "Wait")
                    summary(Self.median(rows, [.receive]), "Receive")
                }
                DisclosureGroup("Each request (\(rows.count))") {
                ForEach(rows) { timing in
                    Button { detail = timing } label: {
                        HStack {
                            Text(timing.name)
                            Spacer()
                            Text("\(timing.totalMs) ms · \(timing.proto)").foregroundStyle(.secondary).font(.callout.monospacedDigit())
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                }
            }
            if let problem = run.problem, run.problemStage == "handshake" { LabErrorRow(text: problem) { go() } }
        }
    }

    private func summary(_ ms: Double?, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.msText(ms)).font(.title3.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func msText(_ ms: Double?) -> String {
        guard let ms else { return "–" }
        return "\(Int(ms.rounded())) ms"
    }

    static func median(_ rows: [LabTiming], _ phases: [LabPhase]) -> Double? {
        let names = Set(phases.map(\.rawValue))
        let values = rows.compactMap { timing -> Double? in
            guard let spans = timing.spans else { return nil }
            let picked = spans.filter { names.contains($0.phase) }
            return picked.isEmpty ? (phases.count > 1 ? 0 : nil) : picked.reduce(0) { $0 + $1.end - $1.start }
        }
        return LabStats.median(values)
    }

    static func spoken(_ timing: LabTiming) -> String {
        var parts: [String] = []
        for span in timing.spans ?? [] {
            let length: Int = Int((span.end - span.start).rounded())
            parts.append("\(span.phase) \(length)")
        }
        return "\(timing.name) request \(timing.totalMs) milliseconds: " + parts.joined(separator: ", ")
    }

    // MARK: M-Lab and the log

    private var mlabCard: some View {
        LabCard(title: "M-Lab speed test", caption: "Opt in, every time", busy: run.running && run.stage == "m-lab") {
            Text("M-Lab runs the speed test Google shows. It measures this phone's connection to a nearby M-Lab server, to compare with the tests above, which measure the path to our server and S3.")
                .font(.callout)
            Toggle("I understand that M-Lab stores and publishes my IP address and the results of this test", isOn: $consent)
            Button {
                consent = false
                run.startMLab()
            } label: {
                Label("Run the M-Lab test (about 25 s)", systemImage: "globe")
            }
            .disabled(!consent || run.running)
            ForEach(run.results.filter { $0.kind == "m-lab" }) { result in
                LabValue(name: result.name, value: "\(LabStats.speed(result.mbps)) Mbit/s")
            }
            if let problem = run.problem, run.problemStage == "m-lab" { LabErrorRow(text: problem) { run.startMLab() } }
        }
    }

    @ViewBuilder private var logCard: some View {
        if !run.events.isEmpty {
            LabCard(title: "Log", caption: "Every request, phase and hash", busy: false) {
                LabLogList(events: Array(run.events.suffix(5).reversed()))
                NavigationLink {
                    LabLogScreen(title: "POC 9 log") { run.events }
                } label: {
                    Label("The whole log (\(run.events.count) lines)", systemImage: "list.bullet.rectangle")
                        .frame(minHeight: 44)
                }
            }
        }
    }
}

/// One bar of the waterfall, worked out before the chart so the chart stays simple to type-check.
struct LabWaterfallBar: Identifiable {
    let id: String
    let row: String
    let phase: String
    let start: Double
    let end: Double
}

struct LabWaterfallTotal: Identifiable {
    let id: String
    let row: String
    let end: Double
    let label: String
}

/// The handshake waterfall: each phase at its real offset, one row per request.
struct LabHandshakeChart: View {
    let rows: [LabTiming]
    let tapped: (LabTiming) -> Void

    private var bars: [LabWaterfallBar] {
        var out: [LabWaterfallBar] = []
        for timing in rows {
            for span in timing.spans ?? [] {
                let start: Double = span.start + 0.5
                let end: Double = max(span.end - 0.5, span.start + 1)
                out.append(LabWaterfallBar(id: timing.name + span.phase, row: timing.name, phase: span.phase, start: start, end: end))
            }
        }
        return out
    }

    private var totals: [LabWaterfallTotal] {
        var out: [LabWaterfallTotal] = []
        for timing in rows {
            let fallback: Double = Double(timing.totalMs)
            let end: Double = timing.spans?.last?.end ?? fallback
            out.append(LabWaterfallTotal(id: timing.name, row: timing.name, end: end, label: "\(timing.totalMs) ms"))
        }
        return out
    }

    var body: some View {
        chart
            .chartForegroundStyleScale(domain: LabPhase.allCases.map(\.rawValue), range: LabPhase.allCases.map(\.colour))
            .chartLegend(.hidden)
            .chartXAxis { axis }
            .chartXAxisLabel("ms")
            .chartOverlay { proxy in overlay(proxy) }
            .frame(height: max(120, CGFloat(rows.count) * 28 + 28))
    }

    private var chart: some View {
        Chart {
            ForEach(bars) { bar in
                BarMark(xStart: .value("Start", bar.start), xEnd: .value("End", bar.end),
                        y: .value("Request", bar.row), height: .fixed(14))
                    .foregroundStyle(by: .value("Phase", bar.phase))
            }
            ForEach(totals) { total in
                PointMark(x: .value("End", total.end), y: .value("Request", total.row))
                    .opacity(0)
                    .annotation(position: .trailing, spacing: 4) {
                        Text(total.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
        }
    }

    private var axis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(Color.secondary.opacity(0.5))
            AxisValueLabel()
        }
    }

    private func overlay(_ proxy: ChartProxy) -> some View {
        Rectangle().fill(.clear).contentShape(Rectangle())
            .onTapGesture { location in
                if let name: String = proxy.value(atY: location.y), let found = rows.first(where: { $0.name == name }) {
                    tapped(found)
                }
            }
    }
}

/// One card of the screen: heading, caption, content.
struct LabCard<Content: View>: View {
    let title: String
    let caption: String?
    let busy: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.headline)
                    if busy { ProgressView().controlSize(.small) }
                }
                if let caption { Text(caption).font(.footnote).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct LabNoResults: View {
    var body: some View {
        ContentUnavailableView("No results yet", systemImage: "chart.bar", description: Text("Run a test to measure this network"))
            .frame(height: 120)
    }
}

struct LabErrorRow: View {
    let text: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout)
            Button("Try again", action: retry).frame(minHeight: 44)
        }
    }
}

struct LabPhaseLegend: View {
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(LabPhase.allCases, id: \.self) { phase in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(phase.colour).frame(width: 10, height: 10)
                    Text(phase.rawValue).font(.caption)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The upload or download card: two tiles, a sentence, throughput by size, and where the time went.
struct LabSpeedCard: View {
    let kind: String
    let title: String
    let caption: String
    let modes: (String, String)
    let laneTitle: String
    let run: LabSpeedRun
    let size: Int
    let retry: () -> Void

    private var samples: [LabSpeedSample] { run.samples.filter { $0.kind == kind } }
    private var sizesSeen: [Int] { Array(Set(samples.map(\.sizeMiB))).sorted() }
    private var focus: Int? {
        if size != 0, sizesSeen.contains(size) { return size }
        return sizesSeen.contains(10) ? 10 : sizesSeen.last
    }

    private func median(_ mode: String, _ size: Int) -> Double? {
        LabStats.median(samples.filter { $0.mode == mode && $0.sizeMiB == size }.map(\.mbps))
    }

    var body: some View {
        LabCard(title: title, caption: caption, busy: run.running && run.stage == kind) {
            if let focus, let a = median(modes.0, focus) {
                let b = median(modes.1, focus)
                let rounds = samples.filter { $0.sizeMiB == focus && $0.mode == modes.0 }.count
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { tile(modes.0, a, LabSeries.one); tile(modes.1, b, LabSeries.four) }
                    VStack(spacing: 12) { tile(modes.0, a, LabSeries.one); tile(modes.1, b, LabSeries.four) }
                }
                if let b {
                    Text("\(modes.1) was \(LabStats.compare(a, b)) (\(focus) MiB, \(rounds) repeat\(rounds == 1 ? "" : "s")).")
                        .font(.callout)
                }
                if sizesSeen.count > 1 { bySize }
                lanes(focus)
            } else {
                LabNoResults()
            }
            if let problem = run.problem, run.problemStage == kind { LabErrorRow(text: problem, retry: retry) }
        }
    }

    static func bars(_ groups: [(Int, String, Double)]) -> [LabSizeBar] {
        var out: [LabSizeBar] = []
        for group in groups { out.append(LabSizeBar(size: "\(group.0) MiB", mode: group.1, mbps: group.2)) }
        return out
    }

    static func dots(_ samples: [LabSpeedSample]) -> [LabSizeBar] {
        var out: [LabSizeBar] = []
        for sample in samples { out.append(LabSizeBar(size: "\(sample.sizeMiB) MiB", mode: sample.mode, mbps: sample.mbps)) }
        return out
    }

    static func spokenGroups(_ groups: [(Int, String, Double)]) -> String {
        var lines: [String] = []
        for group in groups { lines.append("\(group.1), \(group.0) MiB: \(LabStats.speed(group.2)) megabits per second") }
        return lines.joined(separator: ". ")
    }

    static func spokenLanes(_ rows: [LabLane]) -> String {
        var lines: [String] = []
        for lane in rows {
            let from = String(format: "%.2f", lane.start)
            let to = String(format: "%.2f", lane.end)
            lines.append("\(lane.label) from \(from) to \(to) seconds")
        }
        return lines.joined(separator: ". ")
    }

    private func tile(_ label: String, _ mbps: Double?, _ colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 10, height: 10)
                Text(label).font(.subheadline)
            }
            Text(mbps.map(LabStats.speed) ?? "–").font(.title.bold().monospacedDigit())
            Text("Mbit/s, median").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var bySize: some View {
        var groups: [(Int, String, Double)] = []
        for size in sizesSeen {
            for mode in [modes.0, modes.1] {
                if let value = median(mode, size) { groups.append((size, mode, value)) }
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("By size").font(.subheadline.weight(.semibold))
            LabBySizeChart(groups: Self.bars(groups), dots: Self.dots(samples))
            .chartForegroundStyleScale(domain: [modes.0, modes.1], range: [LabSeries.one, LabSeries.four])
            .chartYAxisLabel("Mbit/s")
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 200)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spokenGroups(groups))
        }
    }

    private func lanes(_ size: Int) -> some View {
        let single: LabSpeedSample? = samples.last { $0.mode == modes.0 && $0.sizeMiB == size }
        let parallel: LabSpeedSample? = samples.last { $0.mode == modes.1 && $0.sizeMiB == size }
        var rows: [LabLane] = []
        for lane in single?.lanes ?? [] { rows.append(LabLane(label: modes.0, start: lane.start, end: lane.end)) }
        rows.append(contentsOf: parallel?.lanes ?? [])
        return Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(laneTitle), \(size) MiB").font(.subheadline.weight(.semibold))
                    Chart(rows) { lane in
                        BarMark(xStart: .value("Start", lane.start), xEnd: .value("End", max(lane.end, lane.start + 0.001)),
                                y: .value("Request", lane.label), height: .fixed(12))
                            .foregroundStyle(lane.label == modes.0 ? LabSeries.one : LabSeries.four)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    .chartXAxisLabel("seconds")
                    .frame(height: CGFloat(rows.count) * 24 + 28)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.spokenLanes(rows))
                    Text(size <= 5
                         ? "The slowest of the four sets the time for all of them. At 5 MiB each quarter is 1.25 MiB, so setting up each request weighs more than the bytes."
                         : "The slowest of the four sets the time for all of them.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct LabSizeBar: Identifiable {
    var id = UUID()
    let size: String
    let mode: String
    let mbps: Double
}

/// Grouped bars by size (the median), each repeat a dot over its bar.
struct LabBySizeChart: View {
    let groups: [LabSizeBar]
    let dots: [LabSizeBar]

    var body: some View {
        Chart {
            ForEach(groups) { group in
                BarMark(x: .value("Size", group.size), y: .value("Mbit/s", group.mbps), width: .ratio(0.7))
                    .foregroundStyle(by: .value("Mode", group.mode))
                    .position(by: .value("Mode", group.mode))
                    .annotation(position: .top) {
                        Text(LabStats.speed(group.mbps)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
            ForEach(dots) { dot in
                PointMark(x: .value("Size", dot.size), y: .value("Mbit/s", dot.mbps))
                    .position(by: .value("Mode", dot.mode))
                    .symbol {
                        Circle().fill(Color.secondary)
                            .overlay(Circle().strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 2))
                            .frame(width: 9, height: 9)
                    }
            }
        }
    }
}

/// One handshake as a table: the accessible view of its waterfall row.
struct LabHandshakeDetail: View {
    let timing: LabTiming

    var body: some View {
        NavigationStack {
            List {
                Section("Phases (ms from the start)") {
                    if (timing.spans ?? []).isEmpty { Text("No phase times from iOS for this request.").foregroundStyle(.secondary) }
                    ForEach(timing.spans ?? [], id: \.phase) { span in
                        LabValue(name: span.phase, value: "starts \(Int(span.start.rounded())), lasts \(Int((span.end - span.start).rounded()))")
                    }
                    LabValue(name: "Total", value: "\(timing.totalMs) ms")
                }
                Section("Connection") {
                    LabValue(name: "Protocol", value: timing.proto)
                    LabValue(name: "Connection", value: timing.reused ? "reused" : "new")
                    if let tls = timing.tlsVersion { LabValue(name: "TLS", value: tls) }
                }
            }
            .navigationTitle(timing.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
