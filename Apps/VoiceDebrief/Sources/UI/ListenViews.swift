import SwiftUI

/// One thing asked to be read aloud. `build` is asked again when voice notes from others are switched.
struct ListenRequest: Identifiable {
    let id = UUID()
    var offersOthers = false
    var othersAtFirst = false
    /// False in a sample launch, which makes no sound.
    var playsAtOnce = true
    let build: @MainActor (_ includeOthers: Bool) -> ListenContent?

    /// A note's debrief as it is on screen: the translation when that is shown, the original otherwise.
    @MainActor
    static func note(_ note: Note, translated: [TranslatedLine]? = nil, translatedLocaleId: String? = nil,
                     playsAtOnce: Bool = true) -> ListenRequest? {
        guard let debrief = note.run.debrief else { return nil }
        let ticked = Set(UserDefaults.standard.stringArray(forKey: TaskTicks.key(note.id)) ?? [])
        let shown = translatedLocaleId ?? note.run.localeId
        let items = translated.map { ListenScript.translated($0, localeId: shown, ticked: ticked) }
            ?? ListenScript.debrief(debrief, localeId: shown, ticked: ticked)
        let title = note.title(using: GlossaryStore.shared.rules)
        let content = ListenContent(
            heading: title,
            lockTitle: UserDefaults.standard.bool(forKey: ListenVoices.titleKey) ? title : "A debrief",
            items: items,
            reply: ListenScript.reply(debrief, noteLocaleId: note.run.localeId, shownLocaleId: shown),
            footnotes: ["A model wrote this debrief. Check what matters against the audio."])
        return ListenRequest(playsAtOnce: playsAtOnce) { _ in content }
    }

    /// The last day with notes, from what the app has.
    @MainActor
    static func roundUp(_ notes: @escaping @MainActor () -> [Note], now: Date, projectId: String? = nil,
                        includeOthers: Bool = false) -> ListenRequest {
        let hasOthers = notes().contains(where: \.isReceived)
        return ListenRequest(offersOthers: hasOthers, othersAtFirst: includeOthers) { others in
            let rules = GlossaryStore.shared.rules
            guard let made = ListenRoundUp.make(
                notes(), now: now, calendar: .current, includeOthers: others, projectId: projectId,
                title: { $0.title(using: rules) },
                ticked: { Set(UserDefaults.standard.stringArray(forKey: TaskTicks.key($0)) ?? []) }) else { return nil }
            var footnotes = ["Made from your notes on this device, with no model. Nothing is sent."]
            if made.leftOut > 0 {
                footnotes.append("Not read out: \(made.leftOut == 1 ? "1 note" : "\(made.leftOut) notes"). Notes meant for a person or kept as transcript only are never in a round-up, since others may hear it. Voice notes from others are in it only when switched on, and a long day is cut short.")
            }
            let day = ListenRoundUp.dayName(made.day, now: now, calendar: .current, localeId: "en-GB")
            return ListenContent(heading: day, lockTitle: "A round-up of your notes", items: made.items, footnotes: footnotes)
        }
    }

    /// "Listen to yesterday", or the last day with notes; nil when there is none before today.
    static func roundUpLabel(_ notes: [Note], now: Date, projectId: String? = nil) -> String? {
        guard let day = ListenRoundUp.day(notes, now: now, calendar: .current, projectId: projectId) else { return nil }
        if ListenRoundUp.isYesterday(day, now: now, calendar: .current) { return String(localized: "Listen to yesterday") }
        return String(localized: "Listen to \(ListenRoundUp.dayName(day, now: now, calendar: .current, localeId: AppWords.language.voice))")
    }
}

/// What is being read, with the item marked and the controls under it. Closing it stops the reading.
struct ListenSheet: View {
    let request: ListenRequest
    @State private var content: ListenContent?
    @State private var others = false
    @State private var replyAsked = false
    @AppStorage(ListenSpeed.key) private var speed = ListenSpeed.normal.rawValue
    @Environment(\.dismiss) private var dismiss

    private var player: ListenPlayer { .shared }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    topSection
                    itemsSection
                    notesSection
                }
                .onChange(of: player.index) { _, index in withAnimation { proxy.scrollTo(index, anchor: .center) } }
            }
            .safeAreaInset(edge: .bottom) { ListenControlsBar(speed: $speed) }
            .navigationTitle("Listen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear { begin() }
        .onDisappear { player.stop() }
        .onChange(of: speed) { _, _ in player.again() }
        .onChange(of: others) { _, _ in rebuild() }
    }

    private func begin() {
        guard content == nil else { return }
        others = request.othersAtFirst
        rebuild()
    }

    private func rebuild() {
        guard let made = request.build(others), made != content else { return }
        content = made
        replyAsked = false
        player.load(made)
        if request.playsAtOnce { player.play() }
    }

    private var topSection: some View {
        Section {
            Text(content?.heading ?? "").font(.headline)
            if let notice = player.notice {
                Label(notice, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
            }
            if request.offersOthers {
                Toggle("Include voice notes from others", isOn: $others).font(.subheadline)
            }
        }
    }

    private var itemsSection: some View {
        Section {
            ForEach(Array(player.items.enumerated()), id: \.offset) { index, item in
                ListenRow(item: item, current: index == player.index) { player.jump(to: index) }
                    .id(index)
            }
            if let reply = content?.reply, !reply.isEmpty, !replyAsked {
                Button("Read the suggested reply", systemImage: "text.bubble") {
                    replyAsked = true
                    player.readReply(reply)
                }
            }
        }
    }

    private var notesSection: some View {
        Section {
            ListenVoiceLine()
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(content?.footnotes ?? [], id: \.self) { Text($0) }
                Text("Read aloud by the system's voices on this device. No audio file is made and nothing is sent. It is meant to carry on with the screen locked or in another app; this has not been tried on a device. Closing this page stops it.")
            }
        }
    }
}

private struct ListenRow: View {
    let item: ListenItem
    let current: Bool
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "speaker.wave.2.fill")
                    .imageScale(.small)
                    .foregroundStyle(Color.accentColor)
                    .opacity(current ? 1 : 0)
                    .accessibilityHidden(true)
                Text(item.text)
                    .font(item.kind == .heading ? .headline : .body)
                    .fontWeight(current ? .semibold : nil)
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.borderless)
        .listRowBackground(current ? Color.accentColor.opacity(0.15) : nil)
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
    }
}

/// Which voice was asked for. Which one the system used cannot be told.
private struct ListenVoiceLine: View {
    private var player: ListenPlayer { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Voice asked for: \(player.askedVoice ?? "the system's own")")
            if player.chosenVoiceGone {
                Text("The voice you chose is not on this device any more, so the system's own is asked for.")
                    .foregroundStyle(DS.Palette.amber)
            }
        }
        .font(.footnote)
    }
}

private struct ListenControlsBar: View {
    @Binding var speed: String
    private var player: ListenPlayer { .shared }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 36) {
                button("backward.fill", "Back one") { player.previous() }
                button(player.state == .playing ? "pause.fill" : "play.fill",
                       player.state == .playing ? "Pause" : (player.state == .paused ? "Carry on" : "Play")) { player.toggle() }
                button("forward.fill", "On one") { player.next() }
                button("stop.fill", "Stop") { player.stop() }
            }
            Picker("Speed", selection: $speed) {
                ForEach(ListenSpeed.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title2).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(label)
    }
}

/// The button that opens the reading, as a row of a list.
struct ListenButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "headphones")
        }
        .disabled(disabled)
    }
}
