import SwiftUI

@main
struct VoiceDebriefApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Before any window, so before the welcome can appear or be marked as seen (issue 061). A sample
        // launch says what it wants by launch argument and stores nothing.
        if LaunchOptions.sampleSet() == nil {
            Features.decideDefault()
            ReadyNotice.shared.listen()
        }
    }

    var body: some Scene {
        WindowGroup {
            // One set of engine objects for the whole app, however often this is evaluated.
            RootView(core: .launched)
                .task { ShareFolder.removeLeftOvers() }
                .task { UsageLog.shared.action("app.launch", detail: "\(AppInfo.versionLine()), \(Diagnostics.machineIdentifier())") }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: UsageLog.shared.action("app.active")
            case .inactive: UsageLog.shared.action("app.inactive")
            case .background:
                UsageLog.shared.action("app.background")
                UsageLog.shared.flush()
            @unknown default: break
            }
        }
    }
}
