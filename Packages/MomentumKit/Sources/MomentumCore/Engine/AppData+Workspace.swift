import Foundation

// MARK: - Notes

extension AppData {
    public func note(_ id: UUID) -> Note? {
        notes.first { $0.id == id }
    }

    /// The notes not archived: pinned first, then in their order (new ones first).
    public var activeNotes: [Note] {
        notes.filter { !$0.isArchived }.sorted(by: Self.noteOrder)
    }

    /// The group a note is in: its project's, when it's in one.
    public func groupID(of note: Note) -> UUID? {
        if let projectID = note.projectID, let project = project(projectID) { return project.groupID }
        return note.groupID
    }

    public func notes(inProject id: UUID) -> [Note] {
        activeNotes.filter { $0.projectID == id }
    }

    /// The notes in a group (nil: in none), including those in its projects.
    public func notes(inGroup id: UUID?) -> [Note] {
        activeNotes.filter { groupID(of: $0) == id }
    }

    static func noteOrder(_ lhs: Note, _ rhs: Note) -> Bool {
        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
        return (lhs.sortOrder, rhs.createdAt, lhs.id.uuidString) < (rhs.sortOrder, lhs.createdAt, rhs.id.uuidString)
    }

    /// Adds a note, first in the list. In a project, it's in the project's group.
    @discardableResult
    public mutating func addNote(title: String = "", body: String = "", groupID: UUID? = nil, projectID: UUID? = nil,
                                 isPinned: Bool = false, at now: Date = .now) -> Note {
        let project = projectID.flatMap { self.project($0) }
        let group = project?.groupID ?? groupID.flatMap { storeGroup($0) ? $0 : nil }
        let order = (notes.map(\.sortOrder).min() ?? 1) - 1
        let note = Note(title: title.trimmingCharacters(in: .whitespacesAndNewlines), body: body, groupID: group,
                        projectID: project?.id, isPinned: isPinned, sortOrder: order, createdAt: now)
        notes.append(note)
        notes.sort(by: Self.ordered)
        return note
    }

    /// Edits a note. A change to its title or text marks when; moving it into a project puts it in
    /// the project's group.
    public mutating func updateNote(_ id: UUID, at now: Date = .now, _ change: (inout Note) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let previous = notes[index]
        var note = previous
        change(&note)
        note.id = previous.id
        note.createdAt = previous.createdAt
        if note.title != previous.title || note.body != previous.body { note.updatedAt = now }
        if note.projectID != previous.projectID {
            if let projectID = note.projectID, let project = project(projectID) {
                note.groupID = project.groupID
            } else {
                note.projectID = nil
            }
        }
        if note.groupID != previous.groupID, let group = note.groupID, !storeGroup(group) {
            note.groupID = nil
        }
        guard note != previous, let position = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[position] = note
    }

    public mutating func setNotePinned(_ id: UUID, _ isPinned: Bool) {
        updateNote(id) { $0.isPinned = isPinned }
    }

    public mutating func archiveNote(_ id: UUID, at now: Date = .now) {
        updateNote(id, at: now) { $0.archivedAt = now }
    }

    public mutating func unarchiveNote(_ id: UUID) {
        updateNote(id) { $0.archivedAt = nil }
    }

    public mutating func deleteNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        boardCards.removeAll { $0.id == id }
    }
}

// MARK: - The board

extension AppData {
    /// The board's columns, left to right: as edited, or To do, Doing and Done.
    public var columns: [BoardColumn] {
        boardColumns.isEmpty ? BoardColumn.defaults : boardColumns.sorted(by: Self.ordered)
    }

    public func column(_ id: UUID) -> BoardColumn? {
        columns.first { $0.id == id }
    }

    public func card(_ itemID: UUID) -> BoardCard? {
        boardCards.first { $0.id == itemID }
    }

    /// The column a goal, project or note sits in; nil is "No status", as is a column that's gone.
    public func columnID(of itemID: UUID) -> UUID? {
        guard let id = card(itemID)?.columnID, column(id) != nil else { return nil }
        return id
    }

    /// The defaults become columns of their own before the first edit, so the edit has something
    /// to change. They keep their fixed ids, so another device doing the same agrees.
    private mutating func storeColumns() {
        if boardColumns.isEmpty { boardColumns = BoardColumn.defaults }
    }

    @discardableResult
    public mutating func addColumn(name: String, color: GoalColor = .gray, at now: Date = .now) -> BoardColumn {
        storeColumns()
        let order = (boardColumns.map(\.sortOrder).max() ?? -1) + 1
        let column = BoardColumn(name: Self.cleanName(name, fallback: "New column"), color: color, sortOrder: order, createdAt: now)
        boardColumns.append(column)
        return column
    }

    public mutating func updateColumn(_ id: UUID, _ change: (inout BoardColumn) -> Void) {
        guard column(id) != nil else { return }
        storeColumns()
        guard let index = boardColumns.firstIndex(where: { $0.id == id }) else { return }
        var column = boardColumns[index]
        change(&column)
        column.id = id
        column.name = Self.cleanName(column.name, fallback: boardColumns[index].name)
        boardColumns[index] = column
        boardColumns.sort(by: Self.ordered)
    }

    /// Puts the columns in this order; columns not listed keep their place after them.
    public mutating func reorderColumns(_ ids: [UUID]) {
        storeColumns()
        for (index, id) in ids.enumerated() {
            if let position = boardColumns.firstIndex(where: { $0.id == id }), boardColumns[position].sortOrder != Double(index) {
                boardColumns[position].sortOrder = Double(index)
            }
        }
        boardColumns.sort(by: Self.ordered)
    }

    /// Whether a column can go: the board always keeps one.
    public func canDeleteColumn(_ id: UUID) -> Bool {
        column(id) != nil && columns.count > 1
    }

    /// Removes a column. Its cards go to "No status".
    public mutating func deleteColumn(_ id: UUID, at now: Date = .now) {
        guard canDeleteColumn(id) else { return }
        storeColumns()
        boardColumns.removeAll { $0.id == id }
        for index in boardCards.indices where boardCards[index].columnID == id {
            boardCards[index].columnID = nil
            boardCards[index].movedAt = now
        }
    }

    /// Puts a goal, project or note in a column (nil: "No status"), just before `nextID` there, or
    /// last. Only the moved card changes, unless its neighbors' order has no room left between them.
    public mutating func moveCard(_ itemID: UUID, to columnID: UUID?, before nextID: UUID? = nil, at now: Date = .now) {
        let valid = Set(columns.map(\.id))
        let target = columnID.flatMap { valid.contains($0) ? $0 : nil }
        func inTarget(_ card: BoardCard) -> Bool {
            card.id != itemID && card.columnID.flatMap { valid.contains($0) ? $0 : nil } == target
        }
        var siblings = boardCards.filter(inTarget).sorted(by: Self.ordered)
        func order() -> Double? {
            guard let nextID, let next = siblings.firstIndex(where: { $0.id == nextID }) else {
                return (siblings.last?.sortOrder ?? -1) + 1
            }
            let after = siblings[next].sortOrder
            let before = next > 0 ? siblings[next - 1].sortOrder : after - 1
            let middle = (before + after) / 2
            return middle > before && middle < after ? middle : nil
        }
        var sortOrder = order()
        if sortOrder == nil {
            // No room between the neighbors: number the column afresh, then place it.
            for (index, sibling) in siblings.enumerated() {
                if let position = boardCards.firstIndex(where: { $0.id == sibling.id }) {
                    boardCards[position].sortOrder = Double(index * 2)
                }
            }
            siblings = boardCards.filter(inTarget).sorted(by: Self.ordered)
            sortOrder = order()
        }
        let card = BoardCard(id: itemID, columnID: target, sortOrder: sortOrder ?? 0, movedAt: now)
        if let index = boardCards.firstIndex(where: { $0.id == itemID }) {
            boardCards[index] = card
        } else {
            boardCards.append(card)
        }
        boardCards.sort(by: Self.ordered)
    }

    /// Takes a card off the board's columns: back to "No status", with no place of its own.
    public mutating func removeCard(_ itemID: UUID) {
        boardCards.removeAll { $0.id == itemID }
    }
}
