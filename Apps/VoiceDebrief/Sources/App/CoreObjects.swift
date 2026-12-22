import Foundation

/// The engine objects the screens work on: the note store, the session that records and writes up, and the
/// vault book. Each does work when it is made (the store reads the library and repairs what was cut off, the
/// session sends what is waiting and watches for interruptions, the book reads and tidies the Keychain), so
/// the app makes one set, `launched`, and every window shares it. A view never makes these: SwiftUI builds a
/// view's value as often as it likes.
@MainActor
final class CoreObjects {
    let store: NoteStore
    let session: DebriefSession
    let book: VaultBook
    /// The tab a window opens on.
    let firstTab: RootTab

    init(store: NoteStore, session: DebriefSession, book: VaultBook, firstTab: RootTab = .record) {
        self.store = store
        self.session = session
        self.book = book
        self.firstTab = firstTab
    }

    /// The app's own set, made the first time a window asks for it and never again.
    static let launched: CoreObjects = {
        #if DEBUG
        // Screenshots only (issue 016): launched with -VDSampleData, the app is given invented notes
        // in a temporary folder and a vault book in memory, never the real library or Keychain.
        if let sample = SampleWorld.launched {
            return CoreObjects(store: sample.store, session: sample.session, book: sample.book, firstTab: sample.screen.tab)
        }
        #endif
        let store = NoteStore()
        return CoreObjects(store: store, session: DebriefSession(store: store), book: VaultBook())
    }()
}
