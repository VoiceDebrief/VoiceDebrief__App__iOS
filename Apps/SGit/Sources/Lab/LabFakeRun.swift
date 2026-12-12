#if DEBUG
import SwiftUI

/// A simulated upload for the screen tests (DEBUG only): it walks the same states as a real send of 23 parts
/// (preparing, then parts moving, sent, one waiting) on a timer, without a network, so CI can show whether the
/// dashboard or the home row freezes the app (the owner's send froze on v0.1.166 to v0.1.180, 11 to 12 Dec 2026).
@MainActor
@Observable
final class LabFakeRun: LabTransferShowing {
    var parts: [LabPart] = []
    var totalBytes = 23 * 10_485_760
    var movedBytes = 0
    var liveMbps = 0.0
    var averageMbps = 0.0
    var elapsed: TimeInterval = 0
    var headline = "Preparing"
    var retryAt: Date?
    var lastLine: String? = "POST /api/transfers/create 200 in 527 ms"
    var doneWord: String { "sent" }
    var finished = false
    var active = true
    let speedLog = LabSpeedLog()
    private var tick = 0
    private var timer: Timer?

    func retryNow() { retryAt = nil }

    func start() {
        guard timer == nil else { return }
        speedLog.start { [weak self] in self?.liveMbps }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    /// The same order of changes as LabUploadRun: parts appear while preparing, then move a quarter-second at a time.
    private func step() {
        tick += 1
        elapsed = Double(tick) / 4
        if tick == 1 { parts = (1...23).map { LabPart(number: $0, bytes: 10_485_760) } }
        guard tick > 4 else { return }
        headline = "Sending a file"
        for index in parts.indices {
            let starts = (index / 4) * 8 + 4
            guard tick >= starts else { continue }
            if parts[index].state == .waiting { parts[index].state = .sending; parts[index].attempts = 1 }
            if parts[index].state == .sending {
                parts[index].sentBytes = min(parts[index].bytes, parts[index].sentBytes + 1_400_000)
                if parts[index].sentBytes >= parts[index].bytes { parts[index].state = index == 9 ? .held : .sent }
            }
        }
        movedBytes = parts.reduce(0) { $0 + ($1.state == .held ? 0 : $1.sentBytes) }
        liveMbps = 40 + Double(tick % 7)
        averageMbps = 42
        if parts.contains(where: { $0.state == .held }) { retryAt = Date().addingTimeInterval(15) }
    }
}

/// The dashboard inside a list, as POC 2 shows it, fed by the simulated run.
struct LabFakeDashboardScreen: View {
    @State private var run = LabFakeRun()
    var body: some View {
        NavigationStack {
            List { Section { LabTransferDashboard(run: run) } }
                .navigationTitle("POC 2")
        }
        .onAppear { run.start() }
    }
}

/// The home screen's lab row, fed by the simulated run.
struct LabFakeHomeRowScreen: View {
    @State private var run = LabFakeRun()
    var body: some View {
        NavigationStack {
            List {
                SGSectionRow(section: .lab, thumb: AnyView(LabThumb(parts: run.parts)),
                             detail: AnyView(LabHomeLine(state: .running(verb: "Sending", file: "IMG_1894.mov",
                                                                         fraction: run.fraction, waiting: run.waitingParts))))
            }
            .navigationTitle("Vaults")
        }
        .onAppear { run.start() }
    }
}

/// Only the parts grid and its legend, to tell them apart from the rest of the dashboard.
struct LabFakeGridScreen: View {
    @State private var run = LabFakeRun()
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(alignment: .leading) {
                            LabPartsGrid(parts: run.parts, dim: Int(context.date.timeIntervalSince1970) % 2 == 1)
                            LabPartsLegend()
                        }
                    }
                }
                Section { LabCompositionBar(parts: run.parts) }
            }
            .navigationTitle("Parts")
        }
        .onAppear { run.start() }
    }
}
#endif
