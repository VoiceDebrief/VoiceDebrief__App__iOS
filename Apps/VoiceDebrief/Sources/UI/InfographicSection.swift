import SwiftUI
import UIKit

/// The infographic on a note's page, under the debrief: the button that makes it, and then the card with
/// sharing, another layout and making it again. It is made on a press only.
struct InfographicSection: View {
    let noteId: String
    let session: DebriefSession
    let player: NotePlayer
    /// Nil when the recording is not there.
    let audio: URL?
    @State private var askingOnline = false
    @State private var png: InfographicPNG?
    @State private var pdf: InfographicPDF?
    @Environment(\.colorScheme) private var scheme
    // Read so that agreeing to the online debrief redraws.
    @AppStorage(OnlineDebriefConsent.enabledKey) private var onlineOn = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var onlineVersion = 0

    private var maker: InfographicMaker { .shared }

    var body: some View {
        if let note = session.store.note(noteId) {
            let offer = offerNow(note)
            if offer != .hidden || note.infographic?.layout != nil {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        if let info = note.infographic, let layout = info.layout {
                            card(info, layout: layout, note: note)
                        }
                        if maker.working.contains(noteId) {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Picking out the facts")
                            }
                        } else {
                            controls(note, offer: offer)
                        }
                        if let problem = maker.problems[noteId], !maker.working.contains(noteId) {
                            Label(problem, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
                            if offer.canMake {
                                Button("Try again") { press(offer) }.buttonStyle(.bordered)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .alert(InfographicWording.consentTitle, isPresented: $askingOnline) {
                        Button("Not now", role: .cancel) {}
                        Button(InfographicWording.consentYes) {
                            OnlineDebriefConsent.accept()
                            make(allowOnline: true)
                        }
                    } message: {
                        Text(InfographicWording.consentMessage)
                    }
                }
            }
        }
    }

    private func offerNow(_ note: Note) -> InfographicOffer {
        _ = onlineOn
        _ = onlineVersion
        return InfographicOffer.of(note, reach: DebriefReach.current, consentSince: OnlineDebriefConsent.since())
    }

    private func make(allowOnline: Bool) {
        Task { await maker.make(noteId, session: session, allowOnline: allowOnline) }
    }

    /// Only what the screen said under the button goes: nothing is sent unless it said so.
    private func press(_ offer: InfographicOffer) {
        switch offer {
        case .askOnline: askingOnline = true
        case .make(let online): make(allowOnline: online)
        case .hidden, .refused, .unavailable: break
        }
    }

    // MARK: The card

    @ViewBuilder private func card(_ info: Infographic, layout: InfoKind, note: Note) -> some View {
        InfographicView(info: info, layout: layout, seconds: note.run.audioSeconds, dark: scheme == .dark,
                        playingMs: playing(info), play: playAction(info), playOff: recording)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.hero))
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .task(id: info) {
                png = InfographicExport.png(info, layout: layout, seconds: note.run.audioSeconds).map { InfographicPNG(data: $0) }
                pdf = InfographicExport.pdf(info, layout: layout, seconds: note.run.audioSeconds).map { InfographicPDF(data: $0) }
            }
        if info.words != ShownWordsCache.of(note).fingerprint {
            Label("Made from the earlier words. Make it again to use the words as they are now.", systemImage: Icon.warning)
                .font(.footnote)
                .foregroundStyle(DS.Palette.amber)
        }
        if recording, audio != nil, !info.times.isEmpty {
            small("A recording is being made: finish it to play a moment from here.")
        }
        small(InfographicWording.checked)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { shareAndLayout(info, layout: layout) }
            VStack(alignment: .leading, spacing: 10) { shareAndLayout(info, layout: layout) }
        }
    }

    @ViewBuilder private func shareAndLayout(_ info: Infographic, layout: InfoKind) -> some View {
        if png != nil || pdf != nil {
            Menu {
                if let png { ShareLink("Share as a picture", item: png, preview: SharePreview("Infographic")) }
                if let pdf { ShareLink("Share as a PDF", item: pdf, preview: SharePreview("Infographic")) }
            } label: {
                Label("Share", systemImage: Icon.share)
            }
            .buttonStyle(.bordered)
        }
        if info.layouts.count > 1 {
            Menu {
                ForEach(info.layouts) { other in
                    Button {
                        var changed = info
                        changed.chosen = other
                        session.store.setInfographic(noteId, changed)
                    } label: {
                        if other == layout { Label(other.name, systemImage: "checkmark") } else { Text(other.name) }
                    }
                }
            } label: {
                Label("Try another layout", systemImage: "rectangle.on.rectangle")
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: Making it

    @ViewBuilder private func controls(_ note: Note, offer: InfographicOffer) -> some View {
        let label = note.infographic?.layout == nil ? "Make an infographic" : "Make it again"
        switch offer {
        case .hidden:
            EmptyView()
        case .make(let online):
            button(label, offer: offer)
            small(online
                  ? "Online. " + InfographicWording.sends
                  : "Apple's model picks out the facts on this \(device). Nothing is sent.")
            if online { OnlineUsesLine() }
        case .askOnline(let localModel):
            button(label, offer: offer)
            if localModel { small(InfographicMaker.localModelLeftOut) }
            small("Online only on this \(device). " + InfographicWording.sends + " You are asked to agree first.")
            OnlineUsesLine()
        case .refused(let why), .unavailable(let why):
            small(why)
        }
    }

    private func button(_ label: String, offer: InfographicOffer) -> some View {
        Button { press(offer) } label: {
            Label(label, systemImage: "chart.pie").frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .disabled(session.workingText(for: noteId) != nil)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }

    private var device: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }

    // MARK: Hearing it

    private var recording: Bool { session.recordingNote != nil }

    /// The item the playing position has reached.
    private func playing(_ info: Infographic) -> Int? {
        guard player.isPlaying else { return nil }
        let now = Int(player.position * 1000) + 200
        return info.times.filter { $0 <= now }.max()
    }

    /// Nil when there is no recording, so that no chip is shown.
    private func playAction(_ info: Infographic) -> ((Int) -> Void)? {
        guard let audio else { return nil }
        return { ms in hear(ms, url: audio, info: info) }
    }

    private func hear(_ ms: Int, url: URL, info: Infographic) {
        if player.isPlaying, playing(info) == ms {
            player.toggle()
        } else {
            player.load(url)
            player.play(fromMs: ms)
        }
    }
}

extension InfographicOffer {
    var canMake: Bool {
        switch self {
        case .make, .askOnline: return true
        case .hidden, .refused, .unavailable: return false
        }
    }
}
