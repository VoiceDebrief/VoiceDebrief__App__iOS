import SwiftUI

/// Settings, "Voice and speed": the voices on this device for each language there are debriefs in.
struct ListenVoicesView: View {
    let store: NoteStore
    @AppStorage(ListenSpeed.key) private var speed = ListenSpeed.normal.rawValue
    @AppStorage(ListenVoices.titleKey) private var titleOnLockScreen = false
    @AppStorage(ReadLanguage.key) private var readIn = ""
    @AppStorage("vd.localeId") private var spoken = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var voices: [ListenVoiceInfo] = []

    private var languages: [String] { ListenVoices.languages(store.notes, readIn: readIn, spoken: spoken) }

    var body: some View {
        Form {
            speedSection
            ForEach(languages, id: \.self) { language in
                ListenLanguageSection(language: language, voices: ListenVoices.offered(voices, for: language),
                                      all: voices)
            }
            moreSection
        }
        .readableWidth()
        .navigationTitle("Voice and speed")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { voices = DeviceListenVoice.installed() }
        // A voice may have been added in the system's settings meanwhile.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { voices = DeviceListenVoice.installed() }
        }
        .onDisappear { ListenPlayer.shared.stop() }
    }

    private var speedSection: some View {
        Section {
            Picker("Speed", selection: $speed) {
                ForEach(ListenSpeed.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Toggle("Show the note's title on the lock screen", isOn: $titleOnLockScreen)
        } header: {
            Text("Listening")
        } footer: {
            Text("Off, the lock screen says only that a debrief is being read. On, it shows the note's title, which may be taken from its words. The debrief itself is never put there.")
        }
    }

    private var moreSection: some View {
        Section {
            if let notice = ListenPlayer.shared.notice {
                Label(notice, systemImage: Icon.warning).font(.footnote).foregroundStyle(DS.Palette.amber)
            }
        } footer: {
            Text("To add more voices, open the device's Settings app and look under Accessibility for the spoken content or reading settings, where voices can be downloaded. The names there differ between versions of the system. The app asks the system for the voice you choose; the system may use another, and the app cannot tell which one was heard. Personal Voice is not used.")
        }
    }
}

private struct ListenLanguageSection: View {
    let language: String
    let voices: [ListenVoiceInfo]
    let all: [ListenVoiceInfo]
    @State private var chosen = ""

    var body: some View {
        Section {
            row(nil, name: "The system's own voice", detail: "")
            ForEach(voices) { voice in
                row(voice.id, name: voice.name,
                    detail: "\(voice.qualityName) · \(LocaleNames.name(voice.language))")
            }
        } header: {
            Text(LocaleNames.language(language))
        } footer: {
            if ListenVoices.choose(chosen, for: language, from: all).gone, !all.isEmpty {
                Text("The voice you chose is not on this device any more, so the system's own is asked for.")
            }
        }
        .onAppear { chosen = UserDefaults.standard.string(forKey: ListenVoices.key(language)) ?? "" }
    }

    private func row(_ id: String?, name: String, detail: String) -> some View {
        let selected = chosen == (id ?? "")
        return HStack {
            Button {
                chosen = id ?? ""
                UserDefaults.standard.set(chosen, forKey: ListenVoices.key(language))
            } label: {
                HStack {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).foregroundStyle(Color.primary)
                        if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.secondary) }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            Button("Sample") {
                let text = ListenWords.of(language)?.sample ?? "1, 2, 3."
                ListenPlayer.shared.sample(text, language: language, voiceId: id)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Hear a sample of \(name)")
        }
    }
}
