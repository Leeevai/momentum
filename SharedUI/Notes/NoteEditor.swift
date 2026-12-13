import MomentumCore
import SwiftUI

/// A note, as a page to write on: the title, a quiet line of where it lives and when it changed,
/// and the text. What's typed is saved a moment after typing stops, and when leaving.
struct NoteEditor: View {
    @Environment(GoalStore.self) private var store
    let noteID: UUID

    @State private var title = ""
    @State private var text = ""
    /// What was last loaded or saved, to tell typing apart from a change synced in.
    @State private var saved: (title: String, text: String) = ("", "")
    @State private var loadedID: UUID?
    @State private var confirmingDelete = false
    @FocusState private var focus: Field?

    private enum Field { case title, text }

    var body: some View {
        if let note = store.data.note(noteID) {
            page(note)
        } else {
            EmptyStateView(systemImage: "note.text", title: "No note", message: "It may have been deleted on another device.") {}
        }
    }

    private func page(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: $title, axis: .vertical)
                .font(.title2.weight(.semibold))
                .textFieldStyle(.plain)
                .focused($focus, equals: .title)
                .onSubmit { focus = .text }
                .padding(.bottom, 10)
            metaLine(note)
                .padding(.bottom, 12)
            Rectangle().fill(.quaternary).frame(height: 1)
            TextEditor(text: $text)
                .font(.body)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .focused($focus, equals: .text)
                .padding(.top, 8)
                .padding(.horizontal, -5)
                .frame(maxHeight: .infinity)
                .accessibilityLabel("Text")
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Aurora())
        #if os(iOS)
        // The title field is the page's title; repeating it in the bar is clutter.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        #else
        .navigationTitle(note.displayTitle)
        #endif
        .onAppear { load(note) }
        .onChange(of: noteID) { _, _ in
            if let current = store.data.note(noteID) { load(current) }
        }
        .onChange(of: note) { _, changed in adoptSyncedChange(changed) }
        // A moment after typing stops.
        .task(id: title + "\u{1F}" + text) {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            save()
        }
        .onDisappear {
            save()
            store.discardIfEmpty(noteID)
        }
        .confirmationDialog("Delete this note?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Note", role: .destructive) { store.deleteNote(note) }
        } message: {
            Text("You can undo this.")
        }
    }

    private func metaLine(_ note: Note) -> some View {
        HStack(spacing: 10) {
            NotePlaceMenu(note: note)
            Button {
                store.togglePin(note)
            } label: {
                Label(note.isPinned ? "Pinned" : "Pin", systemImage: note.isPinned ? "pin.fill" : "pin")
            }
            .buttonStyle(.plain)
            .foregroundStyle(note.isPinned ? AnyShapeStyle(Color.accent) : AnyShapeStyle(.secondary))
            Spacer(minLength: 8)
            Text("Edited \(note.updatedAt, format: .relative(presentation: .named))")
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Menu {
                Button(note.isArchived ? "Restore" : "Archive", systemImage: "archivebox") { store.archiveNote(note) }
                Button("Delete…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .foregroundStyle(.secondary)
            .accessibilityLabel("More")
        }
        .font(.caption)
    }

    private func load(_ note: Note) {
        guard loadedID != note.id else { return }
        if let previous = loadedID {
            // Leaving one note for another on the Mac: keep what was typed, or let an empty one go.
            store.saveNote(previous, title: title, body: text)
            store.discardIfEmpty(previous)
        }
        loadedID = note.id
        title = note.title
        text = note.body
        saved = (note.title, note.body)
        // A new, empty note starts at its title.
        if note.title.isEmpty && note.body.isEmpty { focus = .title }
    }

    private func save() {
        guard let loadedID, title != saved.title || text != saved.text else { return }
        saved = (title, text)
        store.saveNote(loadedID, title: title, body: text)
    }

    /// A change synced in from another device replaces the page, unless something's been typed
    /// here since the last save.
    private func adoptSyncedChange(_ note: Note) {
        guard note.id == loadedID, note.title != saved.title || note.body != saved.text,
              title == saved.title, text == saved.text else { return }
        title = note.title
        text = note.body
        saved = (note.title, note.body)
    }
}

/// Where a note lives: a menu of groups, each with its projects.
struct NotePlaceMenu: View {
    @Environment(GoalStore.self) private var store
    let note: Note

    var body: some View {
        let data = store.data
        let groups = data.allGroups()
        Menu {
            Button("No group") { store.place(note.id, groupID: nil, projectID: nil) }
            ForEach(groups) { group in
                let projects = data.projects(inGroup: group.id).filter { !$0.isArchived }
                if projects.isEmpty {
                    Button { store.place(note.id, groupID: group.id, projectID: nil) } label: {
                        Label(group.name, systemImage: group.symbol)
                    }
                } else {
                    Menu {
                        Button("In \(group.name)") { store.place(note.id, groupID: group.id, projectID: nil) }
                        Divider()
                        ForEach(projects) { project in
                            Button { store.place(note.id, groupID: group.id, projectID: project.id) } label: {
                                Label(project.name, systemImage: project.symbol)
                            }
                        }
                    } label: {
                        Label(group.name, systemImage: group.symbol)
                    }
                }
            }
            let loose = data.projects(inGroup: nil).filter { !$0.isArchived }
            if !loose.isEmpty {
                Divider()
                ForEach(loose) { project in
                    Button { store.place(note.id, groupID: nil, projectID: project.id) } label: {
                        Label(project.name, systemImage: project.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let group = place.group {
                    OrganizationIcon(symbol: group.symbol, color: group.color, size: 14)
                } else {
                    Image(systemName: "tray")
                }
                Text(place.label)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .foregroundStyle(.secondary)
        .fixedSize()
        .accessibilityLabel("Place: \(place.label)")
    }

    private var place: (group: GoalGroup?, label: String) {
        let data = store.data
        let group = data.groupID(of: note).flatMap { id in data.allGroups(includingArchived: true).first { $0.id == id } }
        let project = note.projectID.flatMap { data.project($0) }
        let label = [group?.name, project?.name].compactMap { $0 }.joined(separator: " › ")
        return (group, label.isEmpty ? "No group" : label)
    }
}
