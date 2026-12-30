import SwiftUI
import UIKit

/// The one line beside a button or switch that sends words online, with Details: it says what goes and to whom
/// before the press, so that the press can be the yes and no question follows. The words are `OnlineWords`'s.
struct OnlineLine: View {
    let about: OnlineWords.About
    @State private var showing: Bool

    /// `detailsOpen` is for a sample launch's picture.
    init(about: OnlineWords.About, detailsOpen: Bool = false) {
        self.about = about
        _showing = State(initialValue: detailsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(OnlineWords.line(about))
                .font(.footnote)
                .foregroundStyle(DS.Palette.soft)
                .fixedSize(horizontal: false, vertical: true)
            Button { showing = true } label: {
                Text(OnlineWords.detailsLabel)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DS.Palette.strongGreen)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint(OnlineWords.detailsTitle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showing) {
            OnlineDetailsView(about: about)
                #if DEBUG
                // The root's marker is hidden from a UI test while a sheet is up.
                .overlay(alignment: .topLeading) { LaunchMarker() }
                #endif
        }
    }
}

/// What goes online, who receives it, what is kept, when it goes and how to stop. Only to read: it starts nothing.
private struct OnlineDetailsView: View {
    let about: OnlineWords.About
    @Environment(\.dismiss) private var dismiss
    @AppStorage(OnlineAllowance.key) private var uses = Data()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(OnlineWords.details(about, device: deviceWord, limit: OnlineAllowance.limit(uses))) { group($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .navigationTitle(OnlineWords.detailsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(String(localized: "Done")) { dismiss() } }
            }
        }
    }

    private func group(_ group: OnlineWords.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(group.heading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(group.lines, id: \.self) { line in
                Text(line)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var deviceWord: String {
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "device"
        }
    }
}
