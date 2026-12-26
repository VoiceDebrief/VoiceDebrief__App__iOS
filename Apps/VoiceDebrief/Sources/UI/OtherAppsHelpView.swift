import SwiftUI

/// The steps for bringing a voice note in from WhatsApp, Signal and Messages.
struct OtherAppsHelpView: View {
    @AppStorage(HelpLanguage.key) private var choice = ""

    var body: some View {
        List {
            ForEach(OtherAppsHelp.answers(in: HelpLanguage.resolve(choice: choice))) { item in
                Section(item.question) {
                    Text(item.answer)
                }
            }
        }
        .readableWidth()
        .navigationTitle(OtherAppsHelp.title)
        .navigationBarTitleDisplayMode(.inline)
        .helpLanguageChoice()
    }
}
