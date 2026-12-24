import SwiftUI

/// Settings: every part of the app that is not Record or Notes, as ordinary rows, and the settings themselves.
/// It has no navigation stack of its own: `RootView` holds the one stack that its parts open in.
struct SettingsView: View {
    let session: DebriefSession
    let book: VaultBook
    @AppStorage("vd.localeId") private var localeId = ""
    @AppStorage(AutoSave.switchKey) private var autoSave = true
    @AppStorage(AutoSave.vaultKey) private var saveVault = ""
    @AppStorage(Features.key) private var advanced = false
    @AppStorage(OnlineDebriefConsent.enabledKey) private var onlineOn = false
    @Environment(\.features) private var features

    var body: some View {
        Form {
            Section {
                ForEach(SettingsLayout.yourThings) { part in row(part) }
            } header: {
                Text("Your things")
            } footer: {
                Text("Contacts: people, devices and agent sessions a note can be sent to. Vaults: encrypted copies that you own. Identity: your keys and devices. Your words: names the clean text should know.")
            }

            Section {
                if SpeechFileTranscriber.canTranscribe {
                    LabeledContent("Language spoken") {
                        LanguageMenu()
                    }
                } else {
                    Text("Apple's speech model is not available on this device, so notes are kept as audio with no transcript.")
                }
            } footer: {
                if SpeechFileTranscriber.canTranscribe {
                    Text("Apple's speech model needs to know the language before it listens. The debrief is written in the same language.")
                }
            }

            // Also shown with Apple's model here once a note's button has switched it on, so it can be switched off.
            if (DebriefReach.appleReach != .ready && SpeechFileTranscriber.canTranscribe)
                || (onlineOn && OnlineDebriefConsent.isCurrent()) { OnlineDebriefSection() }

            savingSection

            Section("Help and logs") {
                ForEach(SettingsLayout.help(features)) { part in row(part) }
                LabeledContent("Version", value: AppInfo.versionLine())
            }

            advancedSection
        }
        .readableWidth()
        .navigationTitle("Settings")
    }

    private var savingSection: some View {
        Section {
            LabeledContent("Notes on this device", value: "\(session.store.notes.count)")
            Toggle("Save each finished note to a vault", isOn: $autoSave)
            if autoSave {
                let writable = book.vaults.filter(\.canWrite)
                if writable.isEmpty {
                    Text("There is no vault to save into yet. Create one under Vaults, above.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Vault", selection: $saveVault) {
                        Text("The first one").tag("")
                        ForEach(writable) { vault in
                            Text(vault.name).tag(vault.id)
                        }
                    }
                }
            }
        } header: {
            Text("Notes")
        } footer: {
            Text("Every recording is kept on this device as you speak, with its transcript and debrief. With the switch on, a finished note is also written, encrypted, into the vault as one signed commit. Sending to a recipient happens only when you ask. An interrupted recording is always kept on this device; it goes to the vault once it has been transcribed.")
        }
    }

    private var advancedSection: some View {
        Section {
            Toggle("Show advanced features", isOn: $advanced)
            ForEach(SettingsLayout.advanced(features)) { part in row(part) }
            if features.shows(.agents) {
                NavigationLink {
                    ClaudePanesView(session: session, book: book)
                } label: {
                    Label("Live and updates", systemImage: "dot.radiowaves.left.and.right")
                }
            }
            if features.shows(.diagnostics) {
                NavigationLink {
                    DiagnosticsView(session: session)
                } label: {
                    Label("Diagnostics", systemImage: "stethoscope")
                }
            }
            if features.shows(.tools) {
                NavigationLink {
                    TrafficView(log: book.log)
                } label: {
                    Label("Every step the vault engine took", systemImage: "list.bullet.rectangle")
                }
            }
        } header: {
            Text("Advanced")
        } footer: {
            Text("Play, Credit, the Lab, Claude (developer) and the tools used while building the app. Off hides them and deletes nothing. Notes already waiting to be sent are still sent. A vault you gave to Claude stays given.")
        }
    }

    /// One part of the app. The credit row says the balance; the Inbox row how many decisions wait.
    private func row(_ part: RootTab) -> some View {
        NavigationLink(value: part) {
            if part == .credit {
                LabeledContent {
                    Text(Credit.money(CreditLedger.shared.balance))
                } label: {
                    Label(part.title, systemImage: part.symbol)
                }
            } else {
                Label(SettingsLayout.title(part, features), systemImage: part.symbol)
            }
        }
        .badge(part == .inbox ? AgentsDesk.shared.report?.decisions?.count ?? 0 : 0)
    }
}

/// The opt-in online debrief, for a device without Apple Intelligence and for a note Apple's model cannot write: off until the person says yes on a
/// sheet that names who receives the transcript text. The recording is not sent to write it.
private struct OnlineDebriefSection: View {
    @AppStorage(OnlineDebriefConsent.enabledKey) private var enabled = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var version = 0
    @State private var asking = false

    private var isOn: Bool { enabled && version == OnlineDebriefFacts.consentVersion }

    private var footer: String {
        if DebriefReach.appleReach == .ready {
            return "Apple's model writes debriefs on this device, so nothing is sent by itself. A note it cannot write has a button that sends that note's transcript text to \(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName). If Apple's model stops being available while this is on, each new note's transcript text is sent automatically."
        }
        if isOn {
            return "On. The text of each new note's transcript is sent automatically (an older note's only when you press its button) to \(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName) to write its debrief. Recordings are not sent to write them. About 30 notes a month; a long note counts for more."
        }
        return "This device has no Apple Intelligence, so notes get a transcript and no debrief. You can choose to have the transcript text sent online to write one. Off by default."
    }

    var body: some View {
        Section {
            Toggle("Write debriefs online", isOn: Binding(
                get: { isOn },
                set: { on in
                    if on { asking = true } else { OnlineDebriefConsent.withdraw() }
                }))
            .alert(OnlineDebriefConsent.sheetTitle, isPresented: $asking) {
                Button("Not now", role: .cancel) {}
                Button("Send transcripts for debriefs") { OnlineDebriefConsent.accept() }
            } message: {
                Text(OnlineDebriefConsent.sheetMessage)
            }
        } header: {
            Text("Debriefs")
        } footer: {
            Text(footer)
        }
    }
}
