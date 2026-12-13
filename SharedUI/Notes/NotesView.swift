import MomentumCore
import SwiftUI

/// The notes, as a notepad: search, a group to narrow to, pinned notes first. On the Mac the list
/// and the open note sit side by side; on iPhone a note opens as a page.
struct NotesView: View {
    @Environment(GoalStore.self) private var store
    /// Opens a note on iPhone; the Mac shows the selected one beside the list.
    var open: (UUID) -> Void = { _ in }

    @State private var search = ""
    @AppStorage("notes.groupFilter") private var groupFilter = ""

    var body: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            NotesList(search: $search, groupFilter: $groupFilter, open: select, newNote: newNote)
                .frame(width: 300)
            Rectangle().fill(.quaternary).frame(width: 1)
            Group {
                if let id = store.selectedNoteID, store.data.note(id) != nil {
                    NoteEditor(noteID: id)
                } else {
                    EmptyStateView(systemImage: "note.text", title: "No note open",
                                   message: "Pick a note, or start one to think something through.") {
                        Button("New Note", systemImage: "square.and.pencil", action: newNote)
                    }
                    .frame(maxHeight: .infinity)
                    .background(Aurora())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Notes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Note", systemImage: "square.and.pencil", action: newNote)
                    .help("New Note")
            }
        }
        #else
        NotesList(search: $search, groupFilter: $groupFilter, open: open, newNote: newNote)
            .navigationTitle("Notes")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Note", systemImage: "square.and.pencil", action: newNote)
                }
            }
        #endif
    }

    private var filterGroupID: UUID? { UUID(uuidString: groupFilter) }

    private func newNote() {
        let id = store.newNote(groupID: filterGroupID)
        #if os(macOS)
        store.selectedNoteID = id
        #else
        open(id)
        #endif
    }

    private func select(_ id: UUID) {
        store.selectedNoteID = id
    }
}

/// The list of notes, searched and narrowed to a group.
private struct NotesList: View {
    @Environment(GoalStore.self) private var store
    @Binding var search: String
    @Binding var groupFilter: String
    let open: (UUID) -> Void
    let newNote: () -> Void

    var body: some View {
        let notes = shown
        List(selection: selection) {
            #if os(macOS)
            Section {
                searchField
                groupMenu
            }
            .listRowSeparator(.hidden)
            #endif
            ForEach(notes) { note in
                row(note)
                    .tag(note.id)
            }
        }
        #if os(macOS)
        .listStyle(.plain)
        #else
        // Rows sit together in one card, as the rest of the app's panes do.
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(.hidden)
        .background(Aurora())
        .overlay {
            if notes.isEmpty { emptyState }
        }
        #if os(iOS)
        .searchable(text: $search, prompt: "Search notes")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { groupMenu }
        }
        #endif
    }

    private var selection: Binding<UUID?> {
        #if os(macOS)
        Binding(get: { store.selectedNoteID }, set: { if let id = $0 { open(id) } })
        #else
        .constant(nil)
        #endif
    }

    private var groupID: UUID? { UUID(uuidString: groupFilter) }

    /// The notes to show: in the group, matching the search in title or text.
    private var shown: [Note] {
        let data = store.data
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return data.activeNotes.filter { note in
            (groupID == nil || data.groupID(of: note) == groupID)
                && (query.isEmpty || note.title.localizedStandardContains(query) || note.body.localizedStandardContains(query))
        }
    }

    @ViewBuilder private func row(_ note: Note) -> some View {
        #if os(macOS)
        NoteRow(note: note)
            .contextMenu { menu(note) }
        #else
        Button { open(note.id) } label: { NoteRow(note: note) }
            .buttonStyle(.plain)
            .contextMenu { menu(note) }
            .swipeActions(edge: .leading) {
                Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { store.togglePin(note) }
                    .tint(.accent)
            }
            .swipeActions(edge: .trailing) {
                // Red, as the app's tint would otherwise paint it like Archive.
                Button("Delete", systemImage: "trash", role: .destructive) { store.deleteNote(note) }
                    .tint(.red)
                Button("Archive", systemImage: "archivebox") { store.archiveNote(note) }
            }
        #endif
    }

    @ViewBuilder private func menu(_ note: Note) -> some View {
        Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") { store.togglePin(note) }
        Button("Archive", systemImage: "archivebox") { store.archiveNote(note) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { store.deleteNote(note) }
    }

    @ViewBuilder private var emptyState: some View {
        if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            EmptyStateView(systemImage: "note.text", title: groupID == nil ? "No notes yet" : "No notes here",
                           message: "Jot down ideas, plans and what you learn, on their own or in a group or project.") {
                Button("New Note", systemImage: "square.and.pencil", action: newNote)
            }
        } else {
            EmptyStateView(systemImage: "magnifyingglass", title: "No notes match",
                           message: "Nothing in a title or text has those words.") {}
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search notes", text: $search)
                .textFieldStyle(.plain)
            if !search.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: GlassTokens.controlRadius, style: .continuous).fill(.quaternary.opacity(0.5)))
    }

    private var groupMenu: some View {
        let groups = store.data.allGroups()
        let current = groupID.flatMap { id in groups.first { $0.id == id } }
        return Menu {
            Button("All groups") { groupFilter = "" }
            Divider()
            ForEach(groups) { group in
                Button { groupFilter = group.id.uuidString } label: { Label(group.name, systemImage: group.symbol) }
            }
        } label: {
            HStack(spacing: 6) {
                if let current {
                    OrganizationIcon(symbol: current.symbol, color: current.color, size: 16)
                } else {
                    Image(systemName: "square.stack")
                }
                Text(current?.name ?? "All groups")
                Image(systemName: "chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// A note in the list: its title, the first of its text, where it lives and when it changed.
struct NoteRow: View {
    @Environment(GoalStore.self) private var store
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accent)
                }
                Text(note.displayTitle)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
            }
            if !note.preview.isEmpty {
                Text(note.preview)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            HStack(spacing: 6) {
                Text(note.updatedAt, format: .relative(presentation: .named))
                if let group {
                    Text("·")
                    OrganizationIcon(symbol: group.symbol, color: group.color, size: 12)
                    // Where it's kept, as the editor says it: the group, then the project.
                    Text([group.name, project?.name].compactMap { $0 }.joined(separator: " › "))
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var group: GoalGroup? {
        let data = store.data
        return data.groupID(of: note).flatMap { id in data.allGroups(includingArchived: true).first { $0.id == id } }
    }

    private var project: Project? { note.projectID.flatMap(store.data.project) }
}
