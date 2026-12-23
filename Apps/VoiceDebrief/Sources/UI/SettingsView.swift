import SwiftUI

/// Language, and the tools for looking under the bonnet: diagnostics, the lane, the vault engine's log.
struct SettingsView: View {
    let session: DebriefSession
    let book: VaultBook
    @AppStorage("vd.localeId") private var localeId = ""
    @AppStorage(AutoSave.switchKey) private var autoSave = true
    @AppStorage(AutoSave.vaultKey) private var saveVault = ""
    @AppStorage(Features.key) private var advanced = false
    @Environment(\.features) private var features

    var body: some View {
        NavigationStack {
            Form {
                SectionBannerRow(tab: .settings)
                Section {
                    LabeledContent("Language spoken") {
                        LanguageMenu()
                    }
                } footer: {
                    Text("Apple's speech model needs to know the language before it listens. The debrief is written in the same language.")
                }

                if DebriefReach.appleReach != .ready { OnlineDebriefSection() }

                Section {
                    LabeledContent("Notes on this device", value: "\(session.store.notes.count)")
                    Toggle("Save each finished note to a vault", isOn: $autoSave)
                    if autoSave {
                        let writable = book.vaults.filter(\.canWrite)
                        if writable.isEmpty {
                            Text("There is no vault to save into yet. Create one on the Vaults tab.")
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
                    Text("Library")
                } footer: {
                    Text("Every recording is kept on this device as you speak, with its transcript and debrief. With the switch on, a finished note is also written, encrypted, into the vault as one signed commit. Sending to a recipient happens only when you ask. An interrupted recording is always kept on this device; it goes to the vault once it has been transcribed.")
                }

                Section {
                    NavigationLink("Identity") { IdentityView(vaults: book) }
                } footer: {
                    Text("Your key pair, this device's key, and what links them.")
                }

                if features.shows(.credit) {
                    Section {
                        NavigationLink {
                            CreditView()
                        } label: {
                            LabeledContent("Credit", value: Credit.money(CreditLedger.shared.balance))
                        }
                    } footer: {
                        Text("Counts down as the app is used and may go below zero. In this test build a top-up is simulated: no money is taken.")
                    }
                }

                Section {
                    NavigationLink("Recipients") { RecipientsView() }
                } footer: {
                    Text("People, devices and agent sessions a note can be sent to. Add one by scanning its QR code.")
                }

                Section {
                    if features.shows(.lab) {
                        NavigationLink("Lab: one prompt, tools on and off") { LabView(store: session.store) }
                    }
                    NavigationLink("Your words") { GlossaryView() }
                } header: {
                    Text(features.shows(.lab) ? "Experiments" : "Words")
                } footer: {
                    if features.shows(.lab) {
                        Text("The Lab tries Apple's model on one prompt at a time. Your words help the clean text a note can be rewritten into (open a note, then Clean text).")
                    } else {
                        Text("Your words help the clean text a note can be rewritten into (open a note, then Clean text).")
                    }
                }

                Section {
                    Toggle("Show advanced features", isOn: $advanced)
                } footer: {
                    Text("Play, Credit, the Lab, Claude (developer) and the tools used while building the app. Off hides them and deletes nothing. Notes already waiting to be sent are still sent. A vault you gave to Claude stays given.")
                }

                Section("Logs and diagnostics") {
                    if features.shows(.diagnostics) {
                        NavigationLink("Diagnostics") { DiagnosticsView(session: session) }
                    }
                    NavigationLink("Activity log and Share logs") { ActivityView() }
                    if features.shows(.tools) {
                        NavigationLink("Every step the vault engine took") { TrafficView(log: book.log) }
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: AppInfo.versionLine())
                    if features.shows(.about) {
                        NavigationLink("What this build does") { StatusView() }
                    }
                }
            }
            .readableWidth()
            .navigationTitle("Settings")
        }
    }
}

/// The opt-in online debrief, for a device without Apple Intelligence: off until the person says yes on a
/// sheet that names who receives the transcript text. The recording is not sent to write it.
private struct OnlineDebriefSection: View {
    @AppStorage(OnlineDebriefConsent.enabledKey) private var enabled = false
    @AppStorage(OnlineDebriefConsent.versionKey) private var version = 0
    @State private var asking = false

    private var isOn: Bool { enabled && version == OnlineDebriefFacts.consentVersion }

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
            Text(isOn
                 ? "On. The text of each transcript is sent automatically to \(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName) to write its debrief. Recordings are not sent to write them. About 30 notes a month; a long note counts for more."
                 : "This device has no Apple Intelligence, so notes get a transcript and no debrief. You can choose to have the transcript text sent online to write one. Off by default.")
        }
    }
}
