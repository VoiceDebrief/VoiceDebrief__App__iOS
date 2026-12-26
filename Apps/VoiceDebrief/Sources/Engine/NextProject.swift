import Foundation
import Observation

/// The project chosen on Record for the next recording made there. It is in memory only, so every launch starts with none, and
/// it goes back to none once the recording it was used for is kept.
@MainActor
@Observable
final class NextProject {
    static let shared = NextProject()

    var projectId: String?
    /// The recording the choice was put on, and what was put there.
    @ObservationIgnored private var used: (noteId: String, projectId: String)?

    /// Called as a recording starts (the note's id) and ends (nil). A recording thrown away, or with nothing in
    /// it, leaves the choice for the next try, and so does one made with the talk button (`talking`).
    func recordingChanged(_ noteId: String?, talking: Bool = false, store: NoteStore, projects: ProjectStore) {
        if let noteId {
            used = nil
            guard !talking, let chosen = projectId, projects.project(chosen) != nil else { return }
            store.addToProject([noteId], chosen)
            used = (noteId, chosen)
        } else if let last = used {
            if store.note(last.noteId) != nil, projectId == last.projectId { projectId = nil }
            used = nil
        }
    }
}
