import Foundation
import MomentumCore

/// What the board shows a card for.
enum BoardItem: Identifiable, Hashable {
    case goal(Goal)
    case project(Project)
    case note(Note)

    var id: UUID {
        switch self {
        case .goal(let goal): goal.id
        case .project(let project): project.id
        case .note(let note): note.id
        }
    }

    var kind: BoardKind {
        switch self {
        case .goal: .goals
        case .project: .projects
        case .note: .notes
        }
    }

    var title: String {
        switch self {
        case .goal(let goal): goal.name
        case .project(let project): project.name
        case .note(let note): note.displayTitle
        }
    }

    var createdAt: Date {
        switch self {
        case .goal(let goal): goal.createdAt
        case .project(let project): project.createdAt
        case .note(let note): note.createdAt
        }
    }

    /// Where a tap takes it.
    var destination: BoardDestination {
        switch self {
        case .goal(let goal): .goal(goal.id)
        case .project(let project): .project(project.id)
        case .note(let note): .note(note.id)
        }
    }
}

/// A page a card opens.
enum BoardDestination: Hashable {
    case goal(UUID)
    case project(UUID)
    case note(UUID)
}

enum BoardKind: String, CaseIterable, Identifiable {
    case projects, goals, notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projects: "Projects"
        case .goals: "Goals"
        case .notes: "Notes"
        }
    }

    /// One of it, for a card's label.
    var singular: String {
        switch self {
        case .projects: "Project"
        case .goals: "Goal"
        case .notes: "Note"
        }
    }

    var symbol: String {
        switch self {
        case .projects: Project.defaultSymbol
        case .goals: "target"
        case .notes: "note.text"
        }
    }
}

/// A column with its cards; the column is nil for "No status".
struct BoardLane: Identifiable {
    let column: BoardColumn?
    let items: [BoardItem]

    var id: String { column?.id.uuidString ?? "no-status" }
}

/// What the board shows, as the person filtered it.
struct BoardFilter: Equatable {
    var kinds: Set<BoardKind> = Set(BoardKind.allCases)
    /// One group's items, or all when nil.
    var groupID: UUID?

    /// Kept on this device as text: "goals,notes|<group id>".
    init(stored: String) {
        let parts = stored.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if let kinds = parts.first, !kinds.isEmpty {
            let parsed = Set(kinds.split(separator: ",").compactMap { BoardKind(rawValue: String($0)) })
            if !parsed.isEmpty { self.kinds = parsed }
        }
        if parts.count > 1 { groupID = UUID(uuidString: parts[1]) }
    }

    init() {}

    var stored: String {
        BoardKind.allCases.filter(kinds.contains).map(\.rawValue).joined(separator: ",") + "|" + (groupID?.uuidString ?? "")
    }
}

extension AppData {
    /// The board's lanes, left to right, with "No status" first when shown. Within a lane, cards
    /// in their order; items never placed come after them, oldest first.
    func boardLanes(_ filter: BoardFilter, showsNoStatus: Bool) -> [BoardLane] {
        var items: [BoardItem] = []
        if filter.kinds.contains(.projects) {
            items += projects.filter { !$0.isArchived && (filter.groupID == nil || $0.groupID == filter.groupID) }.map(BoardItem.project)
        }
        if filter.kinds.contains(.goals) {
            items += goals.filter { !$0.isArchived && (filter.groupID == nil || groupID(of: $0) == filter.groupID) }.map(BoardItem.goal)
        }
        if filter.kinds.contains(.notes) {
            items += activeNotes.filter { filter.groupID == nil || groupID(of: $0) == filter.groupID }.map(BoardItem.note)
        }
        let cards = Dictionary(boardCards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let columns = self.columns
        let valid = Set(columns.map(\.id))
        let byColumn = Dictionary(grouping: items) { item in cards[item.id]?.columnID.flatMap { valid.contains($0) ? $0 : nil } }
        func sorted(_ items: [BoardItem]) -> [BoardItem] {
            items.sorted { lhs, rhs in
                switch (cards[lhs.id], cards[rhs.id]) {
                case let (left?, right?):
                    return (left.sortOrder, left.movedAt, left.id.uuidString) < (right.sortOrder, right.movedAt, right.id.uuidString)
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): return (lhs.createdAt, lhs.id.uuidString) < (rhs.createdAt, rhs.id.uuidString)
                }
            }
        }
        var lanes = columns.map { BoardLane(column: $0, items: sorted(byColumn[$0.id] ?? [])) }
        if showsNoStatus {
            lanes.insert(BoardLane(column: nil, items: sorted(byColumn[nil] ?? [])), at: 0)
        }
        return lanes
    }

    /// A goal, project or note by id, as a board item.
    func boardItem(_ id: UUID) -> BoardItem? {
        if let goal = goal(id) { return .goal(goal) }
        if let project = project(id) { return .project(project) }
        if let note = note(id) { return .note(note) }
        return nil
    }
}
