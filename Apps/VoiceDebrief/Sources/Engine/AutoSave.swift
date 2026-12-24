import Foundation

/// Finishing a note saves it to a vault, without a button to remember (issue 022). On by default;
/// does nothing until there is a vault that can be written to. The note is already safe on the
/// device, so a save that fails is recorded on the note and never loses anything, and is tried again.
@MainActor
enum AutoSave {
    static let switchKey = "vd.autoSave"
    static let vaultKey = "vd.saveVault"
    /// Tries after the first one.
    static let retries = 3
    /// Notes being saved now, so that a retry does not run beside the save it repeats.
    private static var saving: Set<String> = []

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: switchKey) == nil ? true : UserDefaults.standard.bool(forKey: switchKey)
    }

    static func run(noteId: String, store: NoteStore, book: VaultBook) async {
        guard isOn, let note = store.note(noteId), !note.processing,
              let transcript = note.run.transcript, !transcript.isEmpty else { return }
        let writable = book.vaults.filter(\.canWrite)
        let chosen = UserDefaults.standard.string(forKey: vaultKey) ?? ""
        guard let vault = writable.first(where: { $0.id == chosen }) ?? writable.first else { return }
        // Written down before the try: a save cut off by the app closing is tried again like a failed one.
        let attempt = SaveAttempt(vaultId: vault.id, folder: VaultBook.newFolderId(), at: Date())
        store.setSaveAttempt(noteId, attempt)
        await save(noteId, attempt: attempt, to: vault, store: store, book: book)
    }

    /// Saves that were started and did not succeed, tried again: into the same vault and the same folder, so
    /// that one which did arrive is written over, not made twice. A vault on a server waits for a connection
    /// and its token, without using up a try.
    static func retry(store: NoteStore, book: VaultBook, online: Bool) async {
        guard isOn else { return }
        let ids = store.notes.filter { $0.saveAttempt != nil }.sorted { $0.createdAt < $1.createdAt }.map(\.id)
        for id in ids where !saving.contains(id) {
            guard let note = store.note(id), !note.processing, note.run.transcript?.isEmpty == false,
                  var attempt = note.saveAttempt, attempt.retried < retries,
                  let vault = book.vaults.first(where: { $0.id == attempt.vaultId && $0.canWrite }) else { continue }
            let now = book.current(vault)
            if !now.onDevice {
                guard online, let remote = book.remote(now.remoteId), book.hasToken(remote) else { continue }
            }
            attempt.retried += 1
            store.setSaveAttempt(id, attempt)
            await save(id, attempt: attempt, to: vault, store: store, book: book)
        }
    }

    /// A save asked for by hand: recorded on the note as an automatic one is, so that an earlier "Not saved"
    /// goes. Returns what to say.
    static func byHand(noteId: String, run: DebriefRun, audioURL: URL?, to vault: SavedVault,
                       store: NoteStore, book: VaultBook) async throws -> String {
        do {
            let saved = try await book.save(run: run, audioURL: audioURL, to: vault)
            record(noteId, saved, in: vault, store: store)
            return saved.message
        } catch {
            store.recordSave(noteId, save: nil, problem: VaultBook.describe(error))
            throw error
        }
    }

    private static func save(_ noteId: String, attempt: SaveAttempt, to vault: SavedVault,
                             store: NoteStore, book: VaultBook) async {
        guard let note = store.note(noteId) else { return }
        saving.insert(noteId)
        defer { saving.remove(noteId) }
        do {
            let saved = try await book.save(run: note.run, audioURL: store.audioURL(for: noteId), to: vault,
                                            folder: attempt.folder, date: attempt.at)
            record(noteId, saved, in: vault, store: store)
        } catch {
            store.recordSave(noteId, save: nil, problem: VaultBook.describe(error))
        }
    }

    private static func record(_ noteId: String, _ saved: SavedDebrief, in vault: SavedVault, store: NoteStore) {
        let save = NoteSave(vaultId: vault.id, vaultName: vault.name, at: Date(), audioLeftOut: saved.audioLeftOut ? true : nil)
        store.recordSave(noteId, save: save, problem: nil)
    }
}
