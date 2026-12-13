import Foundation
import Testing
import MomentumCore
@testable import MomentumTools

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 15))!

private func makeTools(_ goals: [Goal]) -> (MomentumTools, FileStore) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("momentum-workspace-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = FileStore(fileURL: folder.appendingPathComponent("data.json"))
    store.replace(with: AppData(goals: goals))
    return (MomentumTools(store: store, calendar: calendar, clock: { now }), store)
}

private func goal(_ name: String) -> Goal {
    Goal(name: name, kind: .count, period: .daily, target: 1, createdAt: calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!)
}

@Suite("MCP tools for notes and the board")
struct WorkspaceToolsTests {
    @Test("add_note keeps a note in a project, list_notes finds it by its words, get_note reads it whole")
    func notes() throws {
        let (tools, store) = makeTools([goal("Write docs")])
        _ = try tools.call("add_group", arguments: ["name": "Work"])
        _ = try tools.call("add_project", arguments: ["name": "Launch", "group": "Work"])
        let added = try tools.call("add_note", arguments: ["title": "Checklist", "body": "Screenshots\nRelease notes", "project": "launch"])
        let data = store.load()
        let note = try #require(data.notes.first)
        let project = try #require(data.projects.first)
        let group = data.groupID(of: note)
        #expect(added.contains("Work › Launch"))
        #expect(note.projectID == project.id)
        #expect(group == project.groupID)
        let found = try tools.call("list_notes", arguments: ["search": "release"])
        let full = try tools.call("get_note", arguments: ["note": "check"])
        #expect(found.contains("Checklist"))
        #expect(full.contains("Release notes"))
    }

    @Test("update_note adds to the text, pins it, and takes it out of its project into the project's group")
    func update() throws {
        let (tools, store) = makeTools([])
        _ = try tools.call("add_group", arguments: ["name": "Work"])
        _ = try tools.call("add_project", arguments: ["name": "Launch", "group": "Work"])
        _ = try tools.call("add_note", arguments: ["title": "Ideas", "body": "One", "project": "Launch"])
        _ = try tools.call("update_note", arguments: ["note": "Ideas", "append": "Two", "pinned": true, "project": ""])
        let data = store.load()
        let note = try #require(data.notes.first)
        let work = try #require(data.groups.first)
        #expect(note.body == "One\nTwo")
        #expect(note.isPinned)
        #expect(note.projectID == nil)
        #expect(note.groupID == work.id)
    }

    @Test("move_card puts a goal and a note in columns in order, and show_board lists them")
    func board() throws {
        let (tools, store) = makeTools([goal("Write docs"), goal("Fix bugs")])
        _ = try tools.call("add_note", arguments: ["title": "Plan"])
        _ = try tools.call("move_card", arguments: ["item": "Write docs", "column": "Doing"])
        _ = try tools.call("move_card", arguments: ["item": "Plan", "column": "doing", "before": "Write docs"])
        let board = try tools.call("show_board", arguments: [:])
        let data = store.load()
        let doing = BoardColumn.defaults[1].id
        let order = data.boardCards.filter { $0.columnID == doing }.sorted { $0.sortOrder < $1.sortOrder }.compactMap { data.boardItemName($0.id) }
        #expect(order == ["Plan", "Write docs"])
        let planLine = try #require(board.range(of: "Note: Plan"))
        let docsLine = try #require(board.range(of: "Goal: Write docs"))
        let unplaced = try #require(board.range(of: "No status (1)"))
        #expect(planLine.lowerBound < docsLine.lowerBound)
        #expect(docsLine.lowerBound < unplaced.lowerBound)
    }

    @Test("Columns: add one, move it first, delete it and its cards go to No status")
    func columns() throws {
        let (tools, store) = makeTools([goal("Write docs")])
        _ = try tools.call("add_column", arguments: ["name": "Review", "color": "orange"])
        _ = try tools.call("update_column", arguments: ["column": "Review", "position": 1])
        _ = try tools.call("move_card", arguments: ["item": "docs", "column": "Review"])
        let names = store.load().columns.map(\.name)
        #expect(names == ["Review", "To do", "Doing", "Done"])
        _ = try tools.call("delete_column", arguments: ["column": "Review"])
        let data = store.load()
        let goalID = try #require(data.goals.first?.id)
        let column = data.columnID(of: goalID)
        #expect(column == nil)
        #expect(throws: ToolError.self) { try tools.call("add_column", arguments: ["name": "doing"]) }
    }

    @Test("Every notes and board tool is listed for clients")
    func listed() {
        let names = Set(MomentumTools.definitions.map(\.name))
        for name in ["list_notes", "get_note", "add_note", "update_note", "delete_note", "show_board", "move_card",
                     "add_column", "update_column", "delete_column"] {
            #expect(names.contains(name))
        }
    }
}

private extension AppData {
    func boardItemName(_ id: UUID) -> String? {
        goal(id)?.name ?? project(id)?.name ?? note(id)?.displayTitle
    }
}
