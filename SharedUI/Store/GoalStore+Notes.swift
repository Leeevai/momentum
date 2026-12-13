import Foundation
import MomentumCore

/// Notes, as their screens change them: each an undoable step.
extension GoalStore {
    /// Starts a note, in a group or project when given, and returns its id.
    @discardableResult
    func newNote(groupID: UUID? = nil, projectID: UUID? = nil) -> UUID {
        var id = UUID()
        perform("New Note") { id = $0.addNote(groupID: groupID, projectID: projectID).id }
        return id
    }

    /// Saves what's been typed, when it changed.
    func saveNote(_ id: UUID, title: String, body: String) {
        guard let note = data.note(id), note.title != title || note.body != body else { return }
        perform("Edit Note") { $0.updateNote(id) { $0.title = title; $0.body = body } }
    }

    /// Puts a note in a project (and so its group), straight in a group, or in neither.
    func place(_ id: UUID, groupID: UUID?, projectID: UUID?) {
        perform("Move Note") { data in
            data.updateNote(id) { note in
                note.projectID = projectID
                note.groupID = groupID
            }
        }
    }

    func togglePin(_ note: Note) {
        perform(note.isPinned ? "Unpin Note" : "Pin Note") { $0.setNotePinned(note.id, !note.isPinned) }
    }

    func archiveNote(_ note: Note) {
        perform(note.isArchived ? "Restore Note" : "Archive Note") { data in
            if note.isArchived { data.unarchiveNote(note.id) } else { data.archiveNote(note.id) }
        }
    }

    /// Shows a note: on the Mac, on the Notes page.
    func showNote(_ id: UUID) {
        selectedNoteID = id
        route = .notes
    }

    func deleteNote(_ note: Note) {
        perform("Delete Note") { $0.deleteNote(note.id) }
    }

    /// A note left with nothing in it goes, without an undo step of its own: starting one and
    /// walking away shouldn't leave "New note" behind.
    func discardIfEmpty(_ id: UUID) {
        guard let note = data.note(id), note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        perform { $0.deleteNote(id) }
        if selectedNoteID == id { selectedNoteID = nil }
    }
}
