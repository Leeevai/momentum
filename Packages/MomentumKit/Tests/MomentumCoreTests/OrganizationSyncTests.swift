import Foundation
import Testing
@testable import MomentumCore

/// A device's copy, changed through the stamper as the app's saves are.
private struct Copy {
    var data: AppData

    mutating func change(at time: Date, _ body: (inout AppData) -> Void) {
        var after = data
        body(&after)
        if after != data { SyncStamper.stamp(&after, from: data, at: time) }
        data = after
    }
}

private func at(_ seconds: Double) -> Date { referenceNow.addingTimeInterval(seconds) }

private func named(_ name: String, category: String = "") -> Goal {
    var goal = checkInGoal()
    goal.name = name
    goal.category = category
    return goal
}

@Suite("Groups and projects: sync and undo")
struct OrganizationSyncTests {
    @Test("Changes stamp the group or project; deleting leaves a tombstone")
    func stamps() {
        var copy = Copy(data: AppData())
        copy.change(at: at(1)) { _ = $0.addProject(name: "Launch") }
        let id = copy.data.projects[0].id
        #expect(copy.data.sync.stamps[SyncState.project(id)] == at(1))
        copy.change(at: at(2)) { $0.deleteProject(id) }
        #expect(copy.data.sync.tombstones[SyncState.project(id)] == at(2))
        copy.change(at: at(3)) { _ = $0.addGroup(name: "Work") }
        let group = copy.data.groups[0].id
        #expect(copy.data.sync.stamps[SyncState.group(group)] == at(3))
    }

    @Test("Two devices' groups and projects merge record by record: the later edit wins, a delete beats older edits")
    func merge() throws {
        var mac = Copy(data: AppData())
        mac.change(at: at(1)) { _ = $0.addProject(name: "Launch") }
        let id = mac.data.projects[0].id
        var phone = Copy(data: mac.data)
        mac.change(at: at(5)) { $0.updateProject(id) { $0.notes = "From the Mac" } }
        phone.change(at: at(3)) { $0.updateProject(id) { $0.notes = "From the phone" } }
        phone.change(at: at(4)) { _ = $0.addGroup(name: "Work") }
        let merged = SyncMerge.merge(mac.data, phone.data)
        let reversed = SyncMerge.merge(phone.data, mac.data)
        let notes = merged.project(id)?.notes
        let groups = merged.groups.map(\.name)
        #expect(notes == "From the Mac")
        #expect(merged == reversed)
        #expect(groups == ["Work"])
        phone.change(at: at(6)) { $0.deleteProject(id) }
        let afterDelete = SyncMerge.merge(mac.data, phone.data).projects
        #expect(afterDelete.isEmpty)
    }

    @Test("Undo takes back a new project and the goal put in it")
    func undo() throws {
        var data = AppData(goals: [named("Write")])
        let before = data
        let project = data.addProject(name: "Launch")
        data.setProject(project.id, forGoal: data.goals[0].id)
        DataPatch(from: before, to: data).undo(on: &data)
        let projects = data.projects
        let goal = try #require(data.goals.first)
        #expect(projects.isEmpty)
        #expect(goal.projectID == nil)
    }

    @Test("Undo brings back a deleted group, and its goals' places")
    func undoDelete() throws {
        var data = AppData(goals: [named("Write")])
        let work = data.addGroup(name: "Work")
        data.setGroup(work.id, forGoal: data.goals[0].id)
        let before = data
        data.deleteGroup(work.id)
        DataPatch(from: before, to: data).undo(on: &data)
        let group = data.storedGroup(work.id)?.name
        let goal = try #require(data.goals.first)
        #expect(group == "Work")
        #expect(goal.groupID == work.id)
        #expect(goal.category == "Work")
    }
}
