import SwiftUI

/// The one quiet line on an empty Record or Notes, for a person who came with a voice note in another app.
/// The screen holds `asked` and shows the sheet (`whatsAppHowTo`), so that the how-to stays open when a note
/// arrives and the line goes.
struct WhatsAppLine: View {
    @Binding var asked: Bool

    var body: some View {
        Button { asked = true } label: {
            Text("Got a WhatsApp voice note? See how to bring it in")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// Help's how-to for voice notes from other apps, in a sheet of its own.
private struct WhatsAppHowToSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HelpLanguage.key) private var choice = ""

    var body: some View {
        NavigationStack {
            // The how-to opens no part of the app, so it has nowhere to go.
            HelpHowToView(id: HelpHowTo.otherApps.id, go: { _ in })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(HelpChrome.of(HelpLanguage.resolve(choice: choice)).done) { dismiss() }
                    }
                }
        }
        .contentMargins(.bottom, 0, for: .scrollContent)
    }
}

extension View {
    func whatsAppHowTo(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) { WhatsAppHowToSheet() }
    }
}
