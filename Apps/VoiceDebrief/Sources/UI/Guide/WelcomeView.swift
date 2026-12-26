import SwiftUI

/// The first launch: what this app does, what to try first, and where things are (the Sherpa's journey
/// for a new tester, website/journeys/). Shown once; the Guide holds the same and more.
struct WelcomeView: View {
    /// True where the online debrief is still to be asked about: the welcome then ends on that page.
    var asksOnline = false

    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var asking = false
    @Environment(\.features) private var features

    private static let creditLine = "This is a test build: the credit balance it shows is test credit, and no money is taken."

    private struct Page: Identifiable {
        let id: Int
        let symbol: String
        let title: String
        let lines: [String]
    }

    private let pages = [
        Page(id: 0, symbol: "waveform", title: "A voice note in, a debrief out",
             lines: ["Record a note. It is saved as you speak, so nothing is lost if you are interrupted.",
                     "When you finish, it is transcribed on this device by Apple's speech model. With Apple Intelligence a debrief is written here too. Without it you get the transcript, and a debrief if you agree to have the transcript text, not the recording, sent online to write it, or download a local model. A note goes to a person only when you send it."]),
        Page(id: 1, symbol: "mic.circle", title: "Try this first",
             lines: ["On Record, check the language you will speak in.",
                     "Tap the green button, speak for ten seconds, and tap it again.",
                     "The note opens and fills in: the transcript, then the debrief where one can be written."]),
        Page(id: 2, symbol: "map", title: "Where things are",
             lines: ["Record: start a note. Notes: every note. Settings: contacts, vaults for encrypted copies, your identity and everything else.",
                     "The Guide, in Settings: what is new in each version, every idea and where it stands, and a picture guide to each feature.",
                     WelcomeView.creditLine]),
    ]

    var body: some View {
        Group {
            if asking { OnlineDebriefPage { dismiss() } } else { tour }
        }
        // It has to be answered: swiping the sheet away is neither a yes nor a "Not now".
        .interactiveDismissDisabled(asksOnline)
    }

    /// Past the last page, or skipped to the end.
    private func finish() {
        if asksOnline { asking = true } else { dismiss() }
    }

    private var tour: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages) { p in
                    ScrollView {
                        VStack(spacing: 18) {
                            Image(systemName: p.symbol).font(.system(size: 56)).foregroundStyle(Color.accentColor)
                                .padding(.top, 48)
                            Text(p.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(p.lines.filter { features.shows(.credit) || $0 != Self.creditLine }, id: \.self) { Text($0) }
                            }
                            .frame(maxWidth: 480, alignment: .leading)
                        }
                        .padding(.horizontal, 24)
                    }
                    .tag(p.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < pages.count - 1 { withAnimation { page += 1 } } else { finish() }
            } label: {
                Text(page < pages.count - 1 || asksOnline ? "Next" : "Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            Button("Skip") { finish() }
                .padding(.bottom, 16)
                .opacity(page < pages.count - 1 ? 1 : 0)
        }
    }
}

/// The one page that asks about the online debrief, on a device that cannot write debriefs itself. It shows
/// the same words as the question in Settings (`OnlineDebriefConsent.sheetMessage`), so what is agreed to
/// does not differ. Nothing is sent before the yes.
struct OnlineDebriefPage: View {
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "text.bubble").font(.system(size: 56)).foregroundStyle(Color.accentColor)
                        .padding(.top, 48)
                        .accessibilityHidden(true)
                    Text(OnlineDebriefConsent.sheetTitle).font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text(OnlineDebriefConsent.sheetMessage)
                        .frame(maxWidth: 480, alignment: .leading)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
            Button {
                OnlineDebriefConsent.accept()
                done()
            } label: {
                Text("Agree and continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            Button("Not now") {
                // Each iPad window may show the page: a yes already given in another one stands.
                if !OnlineDebriefConsent.isCurrent() { OnlineDebriefConsent.withdraw() }
                done()
            }
            .font(.footnote)
            .padding(.bottom, 16)
        }
    }
}

enum WelcomeMemory {
    static let key = "vd.guide.welcomed"
}

private struct WelcomeOnFirstLaunch: ViewModifier {
    private enum Opening: String, Identifiable {
        /// The welcome, and the question after it where it is due.
        case welcome, welcomeThenAsk
        /// The question alone, for an install that already saw the welcome.
        case ask
        var id: String { rawValue }
    }

    @AppStorage(WelcomeMemory.key) private var welcomed = false
    @State private var showing: Opening?

    func body(content: Content) -> some View {
        content
            .sheet(item: $showing, onDismiss: { welcomed = true }) { opening in
                if opening == .ask {
                    OnlineDebriefPage { showing = nil }.interactiveDismissDisabled()
                } else {
                    WelcomeView(asksOnline: opening == .welcomeThenAsk)
                }
            }
            .onAppear {
                if LaunchOptions.screen() == .onlinePage { showing = .ask }
                // Never over the pictures of the other screens: a sample launch is not a first launch.
                guard showing == nil, LaunchOptions.sampleSet() == nil else { return }
                let asks = OnlineDebriefConsent.needsPage(reach: DebriefReach.appleReach)
                if !welcomed {
                    showing = asks ? .welcomeThenAsk : .welcome
                    WhatsNewMemory.seedIfNeeded()
                } else if asks {
                    showing = .ask
                }
            }
    }
}

extension View {
    /// Shows the welcome once, on the first launch, and starts remembering which versions were seen. Where
    /// the online debrief is still to be asked about, asks on one page, once.
    func welcomeOnFirstLaunch() -> some View { modifier(WelcomeOnFirstLaunch()) }
}
