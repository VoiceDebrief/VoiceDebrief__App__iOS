import Foundation
import Observation
@preconcurrency import UserNotifications

/// The note a tapped notification asks to be opened, and voice notes just shared in.
@MainActor
@Observable
final class NoteOpener {
    static let shared = NoteOpener()
    var noteId: String?
    /// The notes made from what was shared, when the app took them in as it opened or came to the front.
    var arrived: [String] = []
    /// The welcome is over the app: what arrives waits for it to close.
    var welcomeUp = false
    /// What waits came while the welcome was up.
    private var waitedForWelcome = false

    /// Under the welcome what comes later joins what waits; otherwise only the newest arrival counts.
    func bring(_ made: [String]) {
        arrived = welcomeUp ? arrived + made : made
        waitedForWelcome = welcomeUp
    }

    /// What waits, handed over once; nothing while the welcome is up or Record is not the place shown.
    func handOver(onRecord: Bool) -> SharedIn? {
        guard !welcomeUp, onRecord, !arrived.isEmpty else { return nil }
        defer { arrived = [] }
        return SharedIn(ids: arrived, welcomeClosing: waitedForWelcome)
    }
}

/// "Your debrief is ready": a local notification for a voice note from another app, only if the person has
/// switched it on. Permission is asked for at that moment and never at launch. The words name nobody and quote
/// nothing, as they show on the lock screen.
@MainActor
final class ReadyNotice: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    static let shared = ReadyNotice()

    nonisolated static let onKey = "vd.notifyReady"
    /// The person has answered, one way or the other: not offered on a note again.
    nonisolated static let answeredKey = "vd.notifyReady.answered"
    nonisolated static let title = "VoiceDebrief"
    nonisolated static let body = "Your debrief is ready."

    nonisolated static func shouldTell(_ note: Note, on: Bool, appInFront: Bool) -> Bool {
        on && !appInFront && note.isReceived && note.run.debrief != nil
    }

    /// Set when the app starts, so that a tap that opens the app is heard. It asks for nothing.
    func listen() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks iOS. False when notifications are not allowed.
    @discardableResult
    func switchOn() async -> Bool {
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        UserDefaults.standard.set(allowed, forKey: Self.onKey)
        UserDefaults.standard.set(true, forKey: Self.answeredKey)
        return allowed
    }

    func switchOff() {
        UserDefaults.standard.set(false, forKey: Self.onKey)
        UserDefaults.standard.set(true, forKey: Self.answeredKey)
    }

    func noteReady(_ note: Note, appInFront: Bool) {
        guard Self.shouldTell(note, on: UserDefaults.standard.bool(forKey: Self.onKey), appInFront: appInFront) else { return }
        let content = UNMutableNotificationContent()
        content.title = Self.title
        content.body = Self.body
        content.sound = .default
        content.userInfo = ["note": note.id]
        let request = UNNotificationRequest(identifier: "vd.ready.\(note.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let id = response.notification.request.content.userInfo["note"] as? String { NoteOpener.shared.noteId = id }
    }
}
