import SwiftUI

/// The first launch: one short page, then Record. Shown once. What else there is to know is in Help and the
/// Guide. It asks nothing: where a debrief would have to be written online, the first note that needs it asks.
struct WelcomeView: View {
    /// What this device can do now: it picks the one line under the big words.
    let reach: DebriefReach

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollView { words }
            Button { dismiss() } label: {
                Text(Self.buttonTitle(waiting: NoteOpener.shared.arrived.count)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    /// Where the button leads: to what was shared before the app was first opened, where something waits.
    static func buttonTitle(waiting: Int) -> String {
        switch waiting {
        case 0: String(localized: "Go to Record")
        case 1: String(localized: "See your note")
        default: String(localized: "See your notes")
        }
    }

    private var words: some View {
        VStack(spacing: 24) {
            Image(systemName: "mic.circle.fill").font(.system(size: 72)).foregroundStyle(DS.Palette.green)
                .padding(.top, 48)
                .accessibilityHidden(true)
            Text("Tap the green button.\nTalk for half a minute.\nTap again.")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(reach.welcomeLine(device: deviceWord))
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }
}

enum WelcomeMemory {
    static let key = "vd.guide.welcomed"
}

/// What is shown over the app as it opens, if anything.
enum WelcomeOpening: String, Identifiable, Sendable {
    case welcome

    var id: String { rawValue }

    /// A new install gets the welcome. Nothing opens by itself after that, whatever was agreed to before: words
    /// go online only from a button or switch that says so (`OnlineWords`).
    static func due(welcomed: Bool) -> WelcomeOpening? { welcomed ? nil : .welcome }
}

private struct WelcomeOnFirstLaunch: ViewModifier {
    @AppStorage(WelcomeMemory.key) private var welcomed = false
    @State private var showing: WelcomeOpening?

    func body(content: Content) -> some View {
        content
            .sheet(item: $showing, onDismiss: closed) { opening in
                sheet(opening)
                    #if DEBUG
                    // The root's marker is hidden from a UI test while a sheet is up.
                    .overlay(alignment: .topLeading) { LaunchMarker() }
                    #endif
            }
            .onAppear {
                if LaunchOptions.screen() == .welcome { showing = .welcome }
                // Never over the pictures of the other screens: a sample launch is not a first launch.
                guard showing == nil, LaunchOptions.sampleSet() == nil else { return }
                showing = WelcomeOpening.due(welcomed: welcomed)
                if showing == .welcome { WhatsNewMemory.seedIfNeeded() }
                // Set as it is asked for, before the share inbox is looked at.
                NoteOpener.shared.welcomeUp = showing != nil
            }
    }

    /// By its button or a swipe.
    private func closed() {
        welcomed = true
        NoteOpener.shared.welcomeUp = false
    }

    @ViewBuilder private func sheet(_ opening: WelcomeOpening) -> some View {
        switch opening {
        case .welcome:
            // Its picture shows the line most devices get, whatever the simulator says it can do.
            WelcomeView(reach: LaunchOptions.sampleSet() == nil ? DebriefReach.current : .ready)
        }
    }
}

extension View {
    /// Shows the welcome once, on the first launch, and starts remembering which versions were seen.
    func welcomeOnFirstLaunch() -> some View { modifier(WelcomeOnFirstLaunch()) }
}
