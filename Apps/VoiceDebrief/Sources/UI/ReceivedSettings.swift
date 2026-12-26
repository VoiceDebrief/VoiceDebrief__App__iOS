import SwiftUI

/// Settings, "Voice notes from other apps": the steps, the notification, and the names kept for the share sheet.
struct ReceivedSettingsSection: View {
    @AppStorage(ReadyNotice.onKey) private var tell = false
    @State private var names: [String] = []
    @State private var notAllowed = false

    var body: some View {
        Section {
            NavigationLink {
                OtherAppsHelpView()
            } label: {
                Label(OtherAppsHelp.title, systemImage: "square.and.arrow.down")
            }
            Toggle("Tell me when a debrief is ready", isOn: Binding(
                get: { tell },
                set: { on in
                    if on {
                        Task { notAllowed = await !ReadyNotice.shared.switchOn() }
                    } else {
                        ReadyNotice.shared.switchOff()
                        notAllowed = false
                    }
                }))
            ForEach(names, id: \.self) { name in
                LabeledContent {
                    Button("Remove", role: .destructive) { remove(name) }
                        .buttonStyle(.borderless)
                } label: {
                    Label(name, systemImage: "person")
                }
            }
        } header: {
            Text("From other apps")
        } footer: {
            Text((notAllowed ? "Notifications are off for VoiceDebrief in the Settings app. " : "")
                 + "The notification is for voice notes from other people and names nobody. A voice note is written up only while VoiceDebrief is open, or for a short while after you leave it."
                 + (names.isEmpty ? "" : " The names are offered on the share sheet; removing one leaves its notes as they are."))
        }
        .onAppear { names = ShareRecordKeeper.shelf?.read()?.senders.map(\.name) ?? [] }
    }

    private func remove(_ name: String) {
        ShareRecordKeeper.shelf?.change { $0.forget(sender: name) }
        names.removeAll { $0 == name }
    }
}
