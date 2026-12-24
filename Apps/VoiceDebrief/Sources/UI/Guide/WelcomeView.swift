import SwiftUI

/// The first launch: what this app does, what to try first, and where things are (the Sherpa's journey
/// for a new tester, website/journeys/). Shown once; the Guide holds the same and more.
struct WelcomeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @Environment(\.features) private var features

    private static let creditLine = "This is a test build: the credit balance it shows is test credit, and no money is taken."

    private struct Page: Identifiable {
        let id: Int
        let symbol: String
        let title: String
        let lines: [String]
    }

    /// On a device without Apple's speech model the lines about transcripts are replaced, not left standing.
    private var pages: [Page] {
        guard !SpeechFileTranscriber.canTranscribe else { return Self.allPages }
        let kept = "This device cannot transcribe: Apple's speech model is not available on it. Notes are kept as audio, with no transcript or debrief. A note goes to a person only when you choose one."
        return [
            Page(id: 0, symbol: "waveform", title: "A voice note, kept", lines: [Self.allPages[0].lines[0], kept]),
            Page(id: 1, symbol: "mic.circle", title: "Try this first",
                 lines: ["Tap the green button, speak for ten seconds, and stop.", "The note opens. You can play it there."]),
            Self.allPages[2],
        ]
    }

    private static let allPages = [
        Page(id: 0, symbol: "waveform", title: "A voice note in, a debrief out",
             lines: ["Record a note. It is saved as you speak, so nothing is lost if you are interrupted.",
                     "When you finish, it is transcribed on this device by Apple's speech model. With Apple Intelligence a debrief is written here too. Without it you get the transcript, unless you switch on online debriefs, which send the transcript text, not the recording, or download a local model. A note goes to a person only when you send it."]),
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
                if page < pages.count - 1 { withAnimation { page += 1 } } else { dismiss() }
            } label: {
                Text(page < pages.count - 1 ? "Next" : "Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            Button("Skip") { dismiss() }
                .padding(.bottom, 16)
                .opacity(page < pages.count - 1 ? 1 : 0)
        }
    }
}

enum WelcomeMemory {
    static let key = "vd.guide.welcomed"
}

private struct WelcomeOnFirstLaunch: ViewModifier {
    @AppStorage(WelcomeMemory.key) private var welcomed = false
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showing, onDismiss: { welcomed = true }) { WelcomeView() }
            .onAppear {
                // Never over the pictures of the screens: a sample launch is not a first launch.
                guard !welcomed, LaunchOptions.sampleSet() == nil else { return }
                showing = true
                WhatsNewMemory.seedIfNeeded()
            }
    }
}

extension View {
    /// Shows the welcome once, on the first launch, and starts remembering which versions were seen.
    func welcomeOnFirstLaunch() -> some View { modifier(WelcomeOnFirstLaunch()) }
}
