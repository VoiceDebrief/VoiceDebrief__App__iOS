import Foundation
import Network
import Observation
import SwiftUI

/// How an upload may use the network (POC 7).
enum LabNetworkPolicy: String, CaseIterable, Identifiable, Sendable {
    case any
    case wifiOnly
    case slowOnMobile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any network, full speed"
        case .wifiOnly: "Wi-Fi only (wait for it)"
        case .slowOnMobile: "On mobile data, start slowly"
        }
    }

    var detail: String {
        switch self {
        case .any: "Sends at once on whatever network the phone has, with the parts in flight you chose."
        case .wifiOnly: "Never uses mobile data: on mobile data the parts wait, and go as soon as Wi-Fi is there."
        case .slowOnMobile: "On mobile data, starts with one part in flight and adds one every 15 seconds up to the number you chose. On Wi-Fi, full speed."
        }
    }

    static let storageKey = "lab.network.policy"
    static var current: LabNetworkPolicy {
        LabNetworkPolicy(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .any
    }
}

/// The phone's network right now, as Network.framework reports it.
@MainActor
@Observable
final class LabNetworkWatch {
    static let shared = LabNetworkWatch()

    struct Snapshot: Sendable, Equatable {
        var satisfied = false
        var wifi = false
        var cellular = false
        var wired = false
        var expensive = false
        var constrained = false

        var summary: String {
            guard satisfied else { return "No network" }
            let kind = wifi ? "Wi-Fi" : cellular ? "Mobile data" : wired ? "Wired" : "Other"
            return kind + (expensive ? ", counted as expensive" : "") + (constrained ? ", Low Data Mode" : "")
        }

        var onMobile: Bool { cellular && !wifi }
    }

    private(set) var now = Snapshot()
    private(set) var changes: [LabEvent] = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let started = Date()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let snapshot = Snapshot(satisfied: path.status == .satisfied, wifi: path.usesInterfaceType(.wifi),
                                    cellular: path.usesInterfaceType(.cellular), wired: path.usesInterfaceType(.wiredEthernet),
                                    expensive: path.isExpensive, constrained: path.isConstrained)
            Task { @MainActor in self?.update(snapshot) }
        }
        monitor.start(queue: DispatchQueue(label: "lab.network"))
    }

    private func update(_ snapshot: Snapshot) {
        guard snapshot != now else { return }
        now = snapshot
        changes.append(LabEvent(ms: Int(Date().timeIntervalSince(started) * 1000), level: 1, stage: "network", text: snapshot.summary))
        LabUploadRun.shared.networkChanged(snapshot.summary)
    }
}

/// POC 7: the network the phone is on, and the rule an upload follows.
struct LabNetworkView: View {
    @State private var watch = LabNetworkWatch.shared
    @AppStorage(LabNetworkPolicy.storageKey) private var policy = LabNetworkPolicy.any.rawValue

    var body: some View {
        List {
            Section("Now") {
                LabValue(name: "Network", value: watch.now.summary)
                LabValue(name: "Wi-Fi", value: watch.now.wifi ? "yes" : "no")
                LabValue(name: "Mobile data", value: watch.now.cellular ? "yes" : "no")
                LabValue(name: "Expensive", value: watch.now.expensive ? "yes" : "no")
                LabValue(name: "Low Data Mode", value: watch.now.constrained ? "on" : "off")
            }
            Section {
                Picker("Rule for uploads", selection: $policy) {
                    ForEach(LabNetworkPolicy.allCases) { item in Text(item.title).tag(item.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Rule for uploads (POC 2 and POC 4)")
            } footer: {
                Text((LabNetworkPolicy(rawValue: policy) ?? .any).detail)
            }
            if !watch.changes.isEmpty {
                Section("Changes since the app opened") {
                    LabLogList(events: Array(watch.changes.reversed()))
                }
            }
        }
        .navigationTitle("POC 7")
    }
}
