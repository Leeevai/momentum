import Foundation
import Testing
@testable import MomentumCore

private func at(_ seconds: Double) -> Date { referenceNow.addingTimeInterval(seconds) }

private func named(_ name: String) -> Goal {
    var goal = checkInGoal()
    goal.name = name
    return goal
}

@Suite("Notes and the board: the data")
struct WorkspaceDataTests {
    @Test("A file from before notes and the board loads with none, and the default columns")
    func decodesOldFile() throws {
        let json = #"{"version":2,"goals":[],"entries":[],"groups":[],"projects":[]}"#
        let data = try DateCoding.decoder().decode(AppData.self, from: Data(json.utf8))
        let notes = data.notes
        let cards = data.boardCards
        let stored = data.boardColumns
        let columns = data.columns.map(\.name)
        #expect(notes.isEmpty)
        #expect(cards.isEmpty)
        #expect(stored.isEmpty)
        #expect(columns == ["To do", "Doing", "Done"])
    }

    @Test("Notes, columns and cards survive a save and a load")
    func roundTrip() throws {
        var data = AppData(goals: [named("Write")])
        let group = data.addGroup(name: "Work", at: referenceNow)
        let note = data.addNote(title: "Ideas", body: "Ship the board", groupID: group.id, isPinned: true, at: referenceNow)
        let review = data.addColumn(name: "Review", color: .orange, at: referenceNow)
        data.moveCard(data.goals[0].id, to: review.id, at: referenceNow)
        data.moveCard(note.id, to: BoardColumn.defaults[0].id, at: referenceNow)
        let decoded = try DateCoding.decoder().decode(AppData.self, from: DateCoding.encoder().encode(data))
        let same = decoded == data
        #expect(same)
    }

    @Test("A damaged note is dropped, not the file; a note missing fields gets defaults")
    func lenientNotes() throws {
        let json = #"{"version":2,"goals":[],"notes":[{"id":"bad","title":5},{"id":"0C5E5B0E-2B7A-4E5A-8E8B-6C3F1A2B3C4D","body":"Just text"}],"boardCards":[{"columnID":"0C5E5B0E-2B7A-4E5A-8E8B-6C3F1A2B3C4D"}]}"#
        let data = try DateCoding.decoder().decode(AppData.self, from: Data(json.utf8))
        let note = try #require(data.notes.first)
        let count = data.notes.count
        let cards = data.boardCards
        let title = note.displayTitle
        #expect(count == 1)
        #expect(title == "Just text")
        #expect(note.isPinned == false)
        #expect(cards.isEmpty)
    }
}

@Suite("Notes")
struct NoteTests {
    @Test("New notes come first, pinned ones before all")
    func order() {
        var data = AppData()
        let first = data.addNote(title: "First", at: at(1))
        let second = data.addNote(title: "Second", at: at(2))
        let pinned = data.addNote(title: "Pinned", at: at(3))
        data.setNotePinned(first.id, true)
        data.updateNote(pinned.id) { $0.isPinned = false }
        let titles = data.activeNotes.map(\.title)
        #expect(titles == ["First", "Pinned", "Second"])
        _ = second
    }

    @Test("Editing the text marks when; moving a note into a project puts it in the project's group")
    func edit() throws {
        var data = AppData()
        let work = data.addGroup(name: "Work")
        let project = data.addProject(name: "Launch", groupID: work.id)
        let note = data.addNote(title: "Plan", at: at(1))
        data.updateNote(note.id, at: at(5)) { $0.body = "Steps" }
        data.updateNote(note.id, at: at(9)) { $0.projectID = project.id }
        let edited = try #require(data.note(note.id))
        let inProject = data.notes(inProject: project.id).map(\.id)
        let inGroup = data.notes(inGroup: work.id).map(\.id)
        #expect(edited.updatedAt == at(5))
        #expect(edited.groupID == work.id)
        #expect(inProject == [note.id])
        #expect(inGroup == [note.id])
    }

    @Test("Deleting a project or group keeps its notes")
    func deletesKeepNotes() throws {
        var data = AppData()
        let work = data.addGroup(name: "Work")
        let project = data.addProject(name: "Launch", groupID: work.id)
        let note = data.addNote(title: "Plan", projectID: project.id)
        data.deleteProject(project.id)
        let afterProject = try #require(data.note(note.id))
        #expect(afterProject.projectID == nil)
        #expect(afterProject.groupID == work.id)
        data.deleteGroup(work.id)
        let afterGroup = try #require(data.note(note.id))
        #expect(afterGroup.groupID == nil)
    }
}

@Suite("The board")
struct BoardTests {
    @Test("Cards go in a column, before another or last; a deleted column's cards go to No status")
    func moves() {
        var data = AppData(goals: [named("A"), named("B"), named("C")])
        let todo = data.columns[0].id
        let ids = data.goals.map(\.id)
        data.moveCard(ids[0], to: todo, at: at(1))
        data.moveCard(ids[1], to: todo, at: at(2))
        data.moveCard(ids[2], to: todo, before: ids[1], at: at(3))
        let order = data.boardCards.filter { $0.columnID == todo }.sorted(by: AppData.ordered).map(\.id)
        #expect(order == [ids[0], ids[2], ids[1]])
        data.deleteColumn(todo, at: at(4))
        let columns = data.columns.map(\.name)
        let left = data.columnID(of: ids[0])
        #expect(columns == ["Doing", "Done"])
        #expect(left == nil)
    }

    @Test("Cards squeezed into the same spot, past what halving the gap allows, keep their order")
    func crowded() {
        var data = AppData(goals: (0..<70).map { named("\($0)") })
        let doing = data.columns[1].id
        let ids = data.goals.map(\.id)
        data.moveCard(ids[0], to: doing)
        data.moveCard(ids[1], to: doing)
        for id in ids.dropFirst(2) { data.moveCard(id, to: doing, before: ids[1]) }
        let order = data.boardCards.filter { $0.columnID == doing }.sorted(by: AppData.ordered).map(\.id)
        let expected = [ids[0]] + ids.dropFirst(2) + [ids[1]]
        #expect(order == expected)
    }

    @Test("The last column stays; editing a default stores the defaults with their fixed ids")
    func columns() {
        var data = AppData()
        let done = BoardColumn.defaults[2].id
        data.updateColumn(done) { $0.name = "Shipped" }
        let stored = data.boardColumns.map(\.id)
        let names = data.columns.map(\.name)
        #expect(stored == BoardColumn.defaults.map(\.id))
        #expect(names == ["To do", "Doing", "Shipped"])
        for column in data.columns { data.deleteColumn(column.id) }
        let left = data.columns.count
        #expect(left == 1)
    }

    @Test("Deleting a goal, project or note takes its card off the board")
    func deletesRemoveCards() {
        var data = AppData(goals: [named("A")])
        let project = data.addProject(name: "Launch")
        let note = data.addNote(title: "Plan")
        let todo = data.columns[0].id
        for id in [data.goals[0].id, project.id, note.id] { data.moveCard(id, to: todo) }
        data.deleteGoal(data.goals[0].id)
        data.deleteProject(project.id)
        data.deleteNote(note.id)
        let cards = data.boardCards
        #expect(cards.isEmpty)
    }
}
