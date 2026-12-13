import Foundation
import MomentumCore

/// Notes and the board, for an MCP client: "jot down the launch checklist in the Launch project",
/// "move Git Course to Doing", "what's on my board?".
extension MomentumTools {
    /// Runs a notes or board tool, or returns nil when `name` isn't one.
    func callWorkspace(_ name: String, _ args: Arguments) throws -> String? {
        switch name {
        case "list_notes": return try listNotes(args)
        case "get_note": return try getNote(args)
        case "add_note": return try addNote(args)
        case "update_note": return try updateNote(args)
        case "delete_note": return try deleteNote(args)
        case "show_board": return try showBoard(args)
        case "move_card": return try moveCard(args)
        case "add_column": return try addColumn(args)
        case "update_column": return try updateColumn(args)
        case "delete_column": return try deleteColumn(args)
        default: return nil
        }
    }

    // MARK: - Notes

    private func listNotes(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let group = try args.string("group").map { try resolveGroup($0, in: data) }
        let project = try args.string("project").map { try resolveProject($0, in: data) }
        let query = args.string("search")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let includeArchived = args.bool("include_archived") ?? false
        let pool = includeArchived ? data.activeNotes + data.notes.filter(\.isArchived) : data.activeNotes
        let notes = pool.filter { note in
            (group == nil || data.groupID(of: note) == group?.id) && (project == nil || note.projectID == project?.id)
                && (query.isEmpty || note.title.localizedStandardContains(query) || note.body.localizedStandardContains(query))
        }
        guard !notes.isEmpty else {
            return query.isEmpty ? "No notes here yet. Add one with add_note." : "No notes match “\(query)”."
        }
        return notes.map { note in
            var line = "- \(note.isPinned ? "📌 " : "")\(note.displayTitle)"
            if !note.preview.isEmpty { line += ": \(note.preview.prefix(120))" }
            line += " (\(placeText(of: note, in: data)), edited \(dayText(note.updatedAt))\(note.isArchived ? ", archived" : ""))"
            return line + " [id: \(note.id)]"
        }.joined(separator: "\n")
    }

    private func getNote(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let note = try resolveNote(args.required("note"), in: data)
        var lines = ["\(note.displayTitle)\(note.isPinned ? " (pinned)" : "")\(note.isArchived ? " (archived)" : "")"]
        lines.append("In: \(placeText(of: note, in: data)). Edited \(dayText(note.updatedAt)). id: \(note.id)")
        if let column = data.columnID(of: note.id).flatMap(data.column) { lines.append("On the board: \(column.name)") }
        lines.append("")
        lines.append(note.body.isEmpty ? "(no text)" : note.body)
        return lines.joined(separator: "\n")
    }

    private func addNote(_ args: Arguments) throws -> String {
        let title = args.string("title") ?? ""
        let body = args.string("body") ?? ""
        guard !(title + body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolError("Give the note a title or some text.")
        }
        let data: AppData = try storage.read()
        let project = try args.string("project").map { try resolveProject($0, in: data) }
        let group = try args.string("group").map { try resolveGroup($0, in: data) }
        let column = try args.string("column").map { try resolveColumn($0, in: data) }
        let pinned = args.bool("pinned") ?? false
        let now = clock()
        var added: Note?
        try writeWorkspace { data in
            let note = data.addNote(title: title, body: body, groupID: group?.id, projectID: project?.id, isPinned: pinned, at: now)
            if let column { data.moveCard(note.id, to: column.id, at: now) }
            added = note
        }
        guard let note = added else { throw ToolError("The note couldn't be saved.") }
        let place = placeText(of: note, in: try storage.read())
        return "Added the note “\(note.displayTitle)” (\(place))\(column.map { ", in \($0.name) on the board" } ?? "")."
    }

    private func updateNote(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let note = try resolveNote(args.required("note"), in: data)
        var changes: [String] = []
        let title = args.string("title")
        if title != nil { changes.append("title") }
        let body = args.string("body")
        if body != nil { changes.append("text replaced") }
        let append = args.string("append")
        if append != nil { changes.append("text added") }
        let project = args.string("project")
        let projectTarget = try project.flatMap { $0.isEmpty ? nil : try resolveProject($0, in: data) }
        let group = args.string("group")
        let groupTarget = try group.flatMap { $0.isEmpty ? nil : try resolveGroup($0, in: data) }
        if project != nil || group != nil { changes.append("moved") }
        let pinned = args.bool("pinned")
        if let pinned { changes.append(pinned ? "pinned" : "unpinned") }
        let archived = args.bool("archived")
        if let archived { changes.append(archived ? "archived" : "restored") }
        guard !changes.isEmpty else { return "Nothing to change on “\(note.displayTitle)”." }
        let currentGroup = data.groupID(of: note)
        let now = clock()
        try writeWorkspace { data in
            data.updateNote(note.id, at: now) { edited in
                if let title { edited.title = title.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let body { edited.body = body }
                if let append, !append.isEmpty {
                    edited.body = edited.body.isEmpty ? append : edited.body + (edited.body.hasSuffix("\n") ? "" : "\n") + append
                }
                if project != nil {
                    edited.projectID = projectTarget?.id
                    // Out of its project, it stays in the project's group unless given another.
                    if projectTarget == nil, group == nil { edited.groupID = currentGroup }
                }
                if group != nil, projectTarget == nil {
                    edited.projectID = nil
                    edited.groupID = groupTarget?.id
                }
                if let pinned { edited.isPinned = pinned }
                if let archived { edited.archivedAt = archived ? now : nil }
            }
        }
        return "Updated “\(note.displayTitle)”: \(changes.joined(separator: ", "))."
    }

    private func deleteNote(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let note = try resolveNote(args.required("note"), in: data)
        try writeWorkspace { $0.deleteNote(note.id) }
        return "Deleted the note “\(note.displayTitle)”."
    }

    // MARK: - The board

    private func showBoard(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let kinds = Set((args.strings("kinds") ?? ["goals", "projects", "notes"]).map { $0.lowercased() })
        let group = try args.string("group").map { try resolveGroup($0, in: data) }
        var items: [(id: UUID, text: String, createdAt: Date)] = []
        if kinds.contains("projects") {
            items += data.projects.filter { !$0.isArchived && (group == nil || $0.groupID == group?.id) }
                .map { ($0.id, "Project: \($0.name) (\($0.status.title.lowercased()))", $0.createdAt) }
        }
        if kinds.contains("goals") {
            items += data.goals.filter { !$0.isArchived && (group == nil || data.groupID(of: $0) == group?.id) }
                .map { ($0.id, "Goal: \($0.name)", $0.createdAt) }
        }
        if kinds.contains("notes") {
            items += data.activeNotes.filter { group == nil || data.groupID(of: $0) == group?.id }
                .map { ($0.id, "Note: \($0.displayTitle)", $0.createdAt) }
        }
        let cards = Dictionary(data.boardCards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byColumn = Dictionary(grouping: items) { data.columnID(of: $0.id) }
        func lane(_ name: String, _ items: [(id: UUID, text: String, createdAt: Date)]) -> String {
            let sorted = items.sorted { lhs, rhs in
                switch (cards[lhs.id], cards[rhs.id]) {
                case let (left?, right?): (left.sortOrder, left.movedAt) < (right.sortOrder, right.movedAt)
                case (.some, nil): true
                case (nil, .some): false
                case (nil, nil): lhs.createdAt < rhs.createdAt
                }
            }
            let lines = sorted.map { "  - \($0.text) [id: \($0.id)]" }
            return "\(name) (\(items.count)):" + (lines.isEmpty ? " empty" : "\n" + lines.joined(separator: "\n"))
        }
        var lanes = data.columns.map { lane($0.name, byColumn[$0.id] ?? []) }
        let unplaced = byColumn[nil] ?? []
        if !unplaced.isEmpty { lanes.append(lane("No status", unplaced)) }
        return lanes.joined(separator: "\n\n")
    }

    private func moveCard(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let item = try resolveItem(args.required("item"), kind: args.string("kind"), in: data)
        let columnText = try args.required("column")
        let column = try Self.isNoStatus(columnText) ? nil : resolveColumn(columnText, in: data)
        let before = try args.string("before").map { try resolveItem($0, kind: nil, in: data) }
        let now = clock()
        if data.columnID(of: item.id) == column?.id, before == nil, data.card(item.id) != nil {
            return "“\(item.name)” is already in \(column?.name ?? "No status")."
        }
        try writeWorkspace { $0.moveCard(item.id, to: column?.id, before: before?.id, at: now) }
        return "Moved “\(item.name)” to \(column?.name ?? "No status")\(before.map { ", before “\($0.name)”" } ?? "")."
    }

    private func addColumn(_ args: Arguments) throws -> String {
        let name = try args.required("name").trimmingCharacters(in: .whitespacesAndNewlines)
        let data: AppData = try storage.read()
        if let existing = data.columns.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            throw ToolError("There's already a column named “\(existing.name)”.")
        }
        let used = Set(data.columns.map(\.color))
        let color = try args.string("color").map(Self.color) ?? GoalColor.suggestionOrder.first { !used.contains($0) } ?? .gray
        let now = clock()
        try writeWorkspace { _ = $0.addColumn(name: name, color: color, at: now) }
        return "Added the column “\(name)” at the end of the board."
    }

    private func updateColumn(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let column = try resolveColumn(args.required("column"), in: data)
        let name = args.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let color = try args.string("color").map(Self.color)
        let position = args.number("position").map { Int($0) }
        guard name?.isEmpty == false || color != nil || position != nil else { return "Nothing to change on “\(column.name)”." }
        try writeWorkspace { data in
            if (name?.isEmpty == false) || color != nil {
                data.updateColumn(column.id) { edited in
                    if let name, !name.isEmpty { edited.name = name }
                    if let color { edited.color = color }
                }
            }
            if let position {
                var ids = data.columns.map(\.id).filter { $0 != column.id }
                ids.insert(column.id, at: min(max(position - 1, 0), ids.count))
                data.reorderColumns(ids)
            }
        }
        return "Updated the column “\(name.flatMap { $0.isEmpty ? nil : $0 } ?? column.name)”."
    }

    private func deleteColumn(_ args: Arguments) throws -> String {
        let data: AppData = try storage.read()
        let column = try resolveColumn(args.required("column"), in: data)
        guard data.canDeleteColumn(column.id) else { throw ToolError("The board keeps at least one column.") }
        let now = clock()
        try writeWorkspace { $0.deleteColumn(column.id, at: now) }
        return "Deleted the column “\(column.name)”; its cards are in No status now."
    }

    // MARK: - Finding notes, columns and items

    /// A note by id, exact title or a unique part of its title or first line; active ones first.
    func resolveNote(_ query: String, in data: AppData) throws -> Note {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text), let note = data.note(id) { return note }
        let ordered = data.activeNotes + data.notes.filter(\.isArchived)
        if let exact = ordered.first(where: { $0.displayTitle.localizedCaseInsensitiveCompare(text) == .orderedSame }) { return exact }
        let matches = ordered.filter { $0.displayTitle.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if matches.count == 1, let note = matches.first { return note }
        throw ToolError(matches.isEmpty
            ? "No note matches “\(text)”. Use list_notes to see them."
            : "“\(text)” matches several notes: \(matches.map { "“\($0.displayTitle)”" }.joined(separator: ", ")).")
    }

    func resolveColumn(_ query: String, in data: AppData) throws -> BoardColumn {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let columns = data.columns
        if let id = UUID(uuidString: text), let column = columns.first(where: { $0.id == id }) { return column }
        if let exact = columns.first(where: { $0.name.localizedCaseInsensitiveCompare(text) == .orderedSame }) { return exact }
        let matches = columns.filter { $0.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if matches.count == 1, let column = matches.first { return column }
        throw ToolError("No single column matches “\(text)”. The columns: \(columns.map { "“\($0.name)”" }.joined(separator: ", ")), or “No status”.")
    }

    /// A goal, project or note on the board, by id or name; `kind` narrows it when names clash.
    private func resolveItem(_ query: String, kind: String?, in data: AppData) throws -> (id: UUID, name: String) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text) {
            if let goal = data.goal(id) { return (id, goal.name) }
            if let project = data.project(id) { return (id, project.name) }
            if let note = data.note(id) { return (id, note.displayTitle) }
        }
        var found: [(id: UUID, name: String)] = []
        var errors: [String] = []
        let kind = kind?.lowercased()
        func attempt(_ resolve: () throws -> (UUID, String)) {
            do { found.append(try resolve()) } catch { errors.append("\(error)") }
        }
        if kind == nil || kind == "goal" { attempt { let goal = try resolveGoal(text, in: data); return (goal.id, goal.name) } }
        if kind == nil || kind == "project" { attempt { let project = try resolveProject(text, in: data); return (project.id, project.name) } }
        if kind == nil || kind == "note" { attempt { let note = try resolveNote(text, in: data); return (note.id, note.displayTitle) } }
        if found.count == 1, let item = found.first { return item }
        if found.count > 1 {
            throw ToolError("“\(text)” is a goal, project or note by more than one name: \(found.map { "“\($0.name)”" }.joined(separator: ", ")). Give kind or the id.")
        }
        throw ToolError("Nothing on the board matches “\(text)”. Use show_board to see what's there.")
    }

    private static func isNoStatus(_ text: String) -> Bool {
        ["no status", "none", "nostatus", ""].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    private func placeText(of note: Note, in data: AppData) -> String {
        let group = data.groupID(of: note).flatMap { id in data.allGroups(includingArchived: true).first { $0.id == id } }
        let project = note.projectID.flatMap(data.project)
        let place = [group?.name, project?.name].compactMap { $0 }.joined(separator: " › ")
        return place.isEmpty ? "no group" : place
    }

    private func dayText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
    }

    private func writeWorkspace(_ change: (inout AppData) -> Void) throws {
        let result = try storage.change(change)
        guard result.after != result.before else {
            throw ToolError("Nothing was saved: the change made no difference, or the data couldn't be read.")
        }
    }
}
