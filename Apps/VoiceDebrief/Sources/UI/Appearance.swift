import SwiftUI
import UIKit

/// Settings, Appearance: light, dark, or what the device says.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "vd.appearance"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Sets the choice on the window this view is in, so that sheets, alerts and menus follow it too, and
/// "System" gives the device's own back at once (`preferredColorScheme(nil)` does not reliably do so on a
/// sheet already up). A view that fixes its own scheme (the share card) keeps it.
struct AppearanceSetter: UIViewRepresentable {
    let appearance: Appearance

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.style = appearance.style
    }

    final class Probe: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            window?.overrideUserInterfaceStyle = style
        }
    }
}
