import SwiftUI

extension EnvironmentValues {
    /// Opens a part of the app from a sheet that has no way there of its own; set by `RootView`.
    @Entry var openPart: @MainActor (RootTab) -> Void = { _ in }
    /// The notes, for counting failures in "Tell us what went wrong"; set by `RootView`.
    @Entry var helpStore: NoteStore? = nil
}

/// The quiet question mark: Help over the page, at what that page is about.
private struct HelpButton: ViewModifier {
    let context: HelpContext
    let placement: ToolbarItemPlacement
    /// False while recording: then it is not there, and an open sheet closes.
    let shown: Bool
    @State private var open = false
    @AppStorage(HelpLanguage.key) private var choice = ""

    func body(content: Content) -> some View {
        content
            .toolbar {
                if shown {
                    ToolbarItem(placement: placement) {
                        Button {
                            open = true
                        } label: {
                            Image(systemName: "questionmark.circle")
                        }
                        .accessibilityLabel(HelpChrome.of(HelpLanguage.resolve(choice: choice)).help)
                    }
                }
            }
            .sheet(isPresented: $open) { HelpSheet(context: context) }
            .onChange(of: shown) { _, now in
                if !now { open = false }
            }
    }
}

extension View {
    /// What Help needs from the shell: the way to a part, and the notes to count failures in.
    func helpDoors(store: NoteStore, open: @escaping @MainActor (RootTab) -> Void) -> some View {
        environment(\.openPart, open).environment(\.helpStore, store)
    }

    func helpButton(_ context: HelpContext, placement: ToolbarItemPlacement = .topBarTrailing, shown: Bool = true) -> some View {
        modifier(HelpButton(context: context, placement: placement, shown: shown))
    }
}

/// Help in a sheet, with its own stack. An Open button closes the sheet and goes there.
private struct HelpSheet: View {
    let context: HelpContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPart) private var openPart
    @AppStorage(HelpLanguage.key) private var choice = ""

    var body: some View {
        NavigationStack {
            HelpView(context: context, go: { tab in
                dismiss()
                openPart(tab)
            })
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(HelpChrome.of(HelpLanguage.resolve(choice: choice)).done) { dismiss() }
                }
            }
        }
        // The room the floating button takes on a page is not wanted here.
        .contentMargins(.bottom, 0, for: .scrollContent)
        .tracked("help.sheet")
    }
}
