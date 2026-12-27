import Foundation

/// The three main places are Record, Notes and Settings (a tab bar on iPhone, a sidebar on iPad and Mac).
/// Every other part of the app is a page inside Settings. This says where each part is, so that anything
/// that asks for a part (`go`, a Guide button, the Lab, a sample launch) lands on it.
extension RootTab {
    static let mainPlaces: [RootTab] = [.record, .library, .settings]

    /// The main place this part is in: itself, or Settings.
    var place: RootTab { Self.mainPlaces.contains(self) ? self : .settings }

    /// The page to open on top of Settings; nil for a main place.
    var settingsPage: RootTab? { Self.mainPlaces.contains(self) ? nil : self }

    /// The floating Talk to Claude button: not on Record, which has its own control, nor where the screen has
    /// its own microphone button (Play, the Lab) that it would cover.
    var allowsTalkButton: Bool { ![.record, .play, .lab].contains(self) }
}

/// Where the floating Talk to Claude button sits, and the room a page leaves at its end for it.
enum TalkButtonPlace {
    /// Raised over a tab bar at the bottom (a phone, a narrow window); in the corner where there is none.
    static func bottomPadding(raised: Bool, overBox: Bool = false) -> CGFloat { (raised ? 90 : 16) + (overBox ? 72 : 0) }

    /// The button of a recording is raised above the box of Notes, but not while the keyboard is up, which
    /// could push it off a phone on its side.
    static func lifts(idleHidden: Bool, keyboardUp: Bool) -> Bool { idleHidden && !keyboardUp }

    /// Where the idle button is left off (Notes' list and answers), it is still there while anything is being
    /// recorded or started.
    static func showsButton(idleHidden: Bool, talking: Bool, recording: Bool) -> Bool {
        !idleHidden || talking || recording
    }

    /// The margin that lets a page's last row scroll above the button. `height` is the button's measured height
    /// with its padding; a bottom tab bar is already outside the page: about 49 points, and about 32 on a
    /// phone on its side.
    static func room(height: CGFloat, raised: Bool, shortBar: Bool = false) -> CGFloat {
        max(0, height - (raised ? (shortBar ? 32 : 49) : 0)) + 8
    }
}

/// The parts listed in Settings, in their groups. Each part is listed once; a hidden part is not listed.
enum SettingsLayout {
    /// The first row, in a group of its own.
    static let first: [RootTab] = [.help]

    static let yourThings: [RootTab] = [.contacts, .vaults, .identity, .words]

    static func help(_ features: Features) -> [RootTab] {
        // With the advanced features off the activity log is still here, to share the logs from.
        features.showsTab(.activity) ? [.guide] : [.guide, .activity]
    }

    /// Under "Show advanced features". The Features rule says which show: a part in use stays.
    static func advanced(_ features: Features) -> [RootTab] {
        [RootTab.inbox, .agents, .play, .credit, .activity, .lab, .about].filter { features.showsTab($0) }
    }

    static func all(_ features: Features) -> [RootTab] {
        first + yourThings + help(features) + advanced(features)
    }

    static func title(_ part: RootTab, _ features: Features) -> String {
        part == .activity && !features.showsTab(.activity) ? "Activity log and Share logs" : part.title
    }
}

/// How going to a part changes what is open on top of Settings, so that Back returns to where the person was.
enum SettingsMove: Equatable {
    /// Start again: Settings, with this part on it, or Settings alone.
    case replace(RootTab?)
    /// Put the part on top of what is open.
    case append(RootTab)
    /// It is open already, lower down: go back to it.
    case popTo(RootTab)

    /// `open` is the parts already on top of Settings, lowest first. `fromSettings` is false when the person
    /// comes from Record or Notes, where what was left open in Settings is not where they came from.
    static func to(_ part: RootTab?, open: [RootTab], fromSettings: Bool) -> SettingsMove {
        guard let part, fromSettings, !open.isEmpty else { return .replace(part) }
        return open.contains(part) ? .popTo(part) : .append(part)
    }
}
