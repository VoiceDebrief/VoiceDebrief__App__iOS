import SwiftUI

/// The steps for bringing a voice note in from WhatsApp, Signal and Messages.
struct OtherAppsHelpView: View {
    var body: some View {
        List {
            ForEach(OtherAppsHelp.answers) { item in
                Section(item.question) {
                    Text(item.answer)
                }
            }
        }
        .readableWidth()
        .navigationTitle(OtherAppsHelp.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
