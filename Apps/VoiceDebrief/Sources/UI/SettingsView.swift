import SwiftUI

/// Language, and the tools for looking under the bonnet: diagnostics, the lane, the vault engine's log.
struct SettingsView: View {
    let session: DebriefSession
    let book: VaultBook
    @AppStorage("vd.localeId") private var localeId = ""
    @AppStorage(AutoSave.switchKey) private var autoSave = true
    @AppStorage(AutoSave.vaultKey) private var saveVault = ""
    @AppStorage(AdvancedMode.key) private var advanced = true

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
                    // A person who has no vault and has not asked for the advanced parts is not shown vault controls.
                    if advanced || !book.vaults.isEmpty {
                        Toggle("Save each finished note to a vault", isOn: $autoSave)
                    }
                    if autoSave, advanced || !book.vaults.isEmpty {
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
                    Text(advanced || !book.vaults.isEmpty
                         ? "Every recording is kept on this device as you speak, with its transcript and debrief. With the switch on, a finished note is also written, encrypted, into the vault as one signed commit. Sending to a recipient happens only when you ask. An interrupted recording is always kept on this device; it goes to the vault once it has been transcribed."
                         : "Every recording is kept on this device as you speak, with its transcript and debrief. Sending to a person happens only when you ask. An interrupted recording is always kept on this device.")
                }

                if advanced {
                    Section {
                        NavigationLink("Identity") { IdentityView(vaults: book) }
                    } footer: {
                        Text("Your key pair, this device's key, and what links them.")
                    }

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
                    if advanced {
                        NavigationLink("Lab: one prompt, tools on and off") { LabView(store: session.store) }
                    }
                    NavigationLink("Your words") { GlossaryView() }
                } header: {
                    Text(advanced ? "Experiments" : "Your words")
                } footer: {
                    Text(advanced
                         ? "The Lab tries Apple's model on one prompt at a time. Your words help the clean text a note can be rewritten into (open a note, then Clean text)."
                         : "Names and words the clean text should know. A word you fix on a note is added here.")
                }

                Section {
                    Toggle("Show advanced parts", isOn: $advanced)
                    if advanced {
                        NavigationLink("Diagnostics") { DiagnosticsView(session: session) }
                        NavigationLink("Every step the vault engine took") { TrafficView(log: book.log) }
                    }
                    // Kept in both: a person asked for logs by support can always find them.
                    NavigationLink("Activity log and Share logs") { ActivityView() }
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Vaults, agents, Claude (developer), games, the Lab and other parts for developers. Hiding them deletes nothing, and notes already saved to a vault stay there.")
                }

                Section("About") {
                    LabeledContent("Version", value: AppInfo.versionLine())
                    if advanced { NavigationLink("What this build does") { StatusView() } }
                }
            }
            .readableWidth()
            .navigationTitle("Settings")
        }
    }
}

/// The opt-in online debrief, for a device without Apple Intelligence: off until the person says yes on a
/// sheet that names who receives the transcript text. The recording never leaves the device.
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
                 ? "On. The text of each transcript is sent automatically to \(OnlineDebriefFacts.serviceName), which passes it to \(OnlineDebriefFacts.modelMaker)'s \(OnlineDebriefFacts.modelName) through \(OnlineDebriefFacts.providerName) to write its debrief. Recordings never leave this device. About 30 notes a month; a long note counts for more."
                 : "This device has no Apple Intelligence, so notes get a transcript and no debrief. You can choose to have the transcript text sent online to write one. Off by default.")
        }
    }
}
