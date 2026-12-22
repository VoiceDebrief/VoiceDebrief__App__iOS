import Foundation
import Testing
@testable import VoiceDebrief

/// The engine objects are made by the app and handed to the views. SwiftUI's own rebuilding cannot be
/// driven from here; this checks what can be: a view built from a set works on that set and makes none of its own.
@Suite("Core objects")
@MainActor
struct CoreObjectsTests {
    @Test func everyRootViewBuiltFromOneSetWorksOnThatSet() {
        let root = NoteStoreTests.temporaryRoot()
        let store = NoteStore(root: root.appending(path: "notes", directoryHint: .isDirectory))
        let book = VaultBook(store: MemoryStore(), localRoot: root.appending(path: "vaults", directoryHint: .isDirectory),
                             cacheRoot: root.appending(path: "cache", directoryHint: .isDirectory))
        let core = CoreObjects(store: store, session: DebriefSession(store: store), book: book)

        for view in [RootView(core: core), RootView(core: core)] {
            #expect(view.core.store === store)
            #expect(view.core.session === core.session)
            #expect(view.core.book === book)
        }
    }
}
