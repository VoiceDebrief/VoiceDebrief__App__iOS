import Foundation

/// The app's side of the share sheet: it looks in the share inbox when it opens, each time it becomes
/// active, and when the extension says a parcel is complete (a Darwin notification, which reaches the app
/// only while it is running), and turns what is waiting into notes (`DebriefSession.takeShared`).
@MainActor
final class ShareIntake {
    static let shared = ShareIntake()

    private var session: DebriefSession?
    private var listening = false
    /// A look made as the app opened or came to the front has not yet been answered.
    private var arriving = false

    /// Whether what is taken now is shown to the person: not what comes in while they are using the app.
    static func isArrival(comingToFront: Bool, inFront: Bool) -> Bool { comingToFront || !inFront }

    /// Starts watching for the extension, and takes what is already waiting.
    func start(session: DebriefSession) {
        self.session = session
        if !listening {
            listening = true
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(), nil,
                { _, _, _, _, _ in Task { @MainActor in ShareIntake.shared.takeWaiting() } },
                ShareInbox.darwinNotification as CFString, nil, .deliverImmediately)
        }
        takeWaiting(comingToFront: true)
    }

    /// Takes every waiting parcel into the library. Does nothing in a build without the App Group.
    func takeWaiting(comingToFront: Bool = false) {
        guard let session, let inbox = ShareInbox.shared(), !inbox.waiting().isEmpty else { return }
        // Noted now, not in the task: whichever look takes the parcels knows the app was coming to the front.
        if Self.isArrival(comingToFront: comingToFront, inFront: session.appIsInFront()) { arriving = true }
        Task { @MainActor in
            let localeId = await Self.localeId()
            let made = session.takeShared(from: inbox, localeId: localeId, shelf: ShareShelf.shared())
            if arriving, !made.isEmpty { NoteOpener.shared.arrived = made }
            arriving = false
        }
    }

    /// The language chosen on the Record screen, or else the one closest to the device's.
    static func localeId() async -> String {
        let chosen = UserDefaults.standard.string(forKey: "vd.localeId") ?? ""
        if !chosen.isEmpty { return chosen }
        return await SpeechFileTranscriber.defaultLocaleId() ?? Locale.current.identifier(.bcp47)
    }
}
