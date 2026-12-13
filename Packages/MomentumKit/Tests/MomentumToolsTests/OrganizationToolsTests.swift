import Foundation
import Testing
import MomentumCore
@testable import MomentumTools

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    calendar.firstWeekday = 2
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 15))!

private func makeTools(_ goals: [Goal]) -> (MomentumTools, FileStore) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("momentum-org-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = FileStore(fileURL: folder.appendingPathComponent("data.json"))
    // Written outright: an update saves nothing for a change that makes no difference (no goals).
    store.replace(with: AppData(goals: goals))
    return (MomentumTools(store: store, calendar: calendar, clock: { now }), store)
}

private func goal(_ name: String, category: String = "") -> Goal {
    Goal(name: name, category: category, kind: .count, period: .daily, target: 1,
         createdAt: calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!)
}

@Suite("MCP tools for groups and projects")
struct OrganizationToolsTests {
    @Test("add_project makes a project in a group, with the goals named, and get_project reads it back")
    func addAndGetProject() throws {
        let (tools, store) = makeTools([goal("Write docs"), goal("Fix bugs"), goal("Run", category: "Health")])
        _ = try tools.call("add_group", arguments: ["name": "Work", "symbol": "briefcase", "color": "indigo"])
        let added = try tools.call("add_project", arguments: [
            "name": "Launch", "group": "work", "due": "2026-12-20", "details": "Ship 1.0", "goals": ["docs", "bugs"],
        ])
        let data = store.load()
        let project = try #require(data.projects.first)
        let members = data.goals(inProject: project.id).map(\.name)
        let group = data.groupID(of: try #require(data.goals.first)).flatMap(data.group)?.name
        let page = try tools.call("get_project", arguments: ["project": "launch"])
        #expect(added.contains("Added the project “Launch” in “Work”"))
        #expect(members == ["Write docs", "Fix bugs"])
        #expect(group == "Work")
        #expect(page.contains("Due: "))
        #expect(page.contains("10 days left"))
        #expect(page.contains("0 of 2 goals done"))
    }

    @Test("update_project changes status, notes, dates and links")
    func updateProject() throws {
        let (tools, store) = makeTools([goal("Write docs")])
        _ = try tools.call("add_project", arguments: ["name": "Launch", "due": "2026-12-20"])
        _ = try tools.call("update_project", arguments: [
            "project": "Launch", "status": "done", "append_notes": "Shipped on time", "due": "", "add_link": "https://example.com/board",
        ])
        let project = try #require(store.load().projects.first)
        let status = project.status
        let completed = project.completedAt
        let due = project.dueDate
        let notes = project.notes
        let links = project.links.map(\.url.absoluteString)
        #expect(status == .done)
        #expect(completed == now)
        #expect(due == nil)
        #expect(notes == "Shipped on time")
        #expect(links == ["https://example.com/board"])
    }

    @Test("move_goal puts a goal in a project, out of it, and in a group")
    func moveGoal() throws {
        let (tools, store) = makeTools([goal("Write docs"), goal("Run", category: "Health")])
        _ = try tools.call("add_project", arguments: ["name": "Launch", "group": "Health"])
        _ = try tools.call("move_goal", arguments: ["goal": "docs", "project": "Launch"])
        let inProject = try #require(store.load().goals.first).projectID
        #expect(inProject != nil)
        _ = try tools.call("move_goal", arguments: ["goal": "docs", "project": ""])
        let left = try #require(store.load().goals.first)
        let stillHealth = store.load().groupID(of: left).flatMap(store.load().group)?.name
        #expect(left.projectID == nil)
        #expect(stillHealth == "Health")
        _ = try tools.call("move_goal", arguments: ["goal": "docs", "group": ""])
        let ungrouped = try #require(store.load().goals.first)
        let group = store.load().groupID(of: ungrouped)
        #expect(group == nil)
        #expect(throws: ToolError.self) { try tools.call("move_goal", arguments: ["goal": "docs"]) }
    }

    @Test("add_goal can put the new goal straight in a project")
    func addGoalInProject() throws {
        let (tools, store) = makeTools([])
        _ = try tools.call("add_group", arguments: ["name": "Learning"])
        _ = try tools.call("add_project", arguments: ["name": "Learn Rust", "group": "Learning"])
        let text = try tools.call("add_goal", arguments: ["name": "Rust book", "kind": "amount", "target": 10, "unit": "pages", "project": "rust"])
        let data = store.load()
        let added = try #require(data.goals.first)
        let project = data.project(of: added)?.name
        let category = added.category
        #expect(text.contains("in the project “Learn Rust”"))
        #expect(project == "Learn Rust")
        #expect(category == "Learning")
    }

    @Test("list_groups and list_goals show goals by group, categories included")
    func listing() throws {
        let (tools, _) = makeTools([goal("Run", category: "Health"), goal("Write docs")])
        _ = try tools.call("add_project", arguments: ["name": "Launch", "goals": ["docs"]])
        let groups = try tools.call("list_groups", arguments: [:])
        let goals = try tools.call("list_goals", arguments: [:])
        #expect(groups.contains("Health"))
        #expect(groups.contains("project Launch"))
        #expect(goals.contains("Health:"))
        #expect(goals.contains("(project: Launch)"))
    }

    @Test("update_group renames the group and its goals' category; unknown names are refused")
    func updateGroup() throws {
        let (tools, store) = makeTools([goal("Run", category: "Health")])
        _ = try tools.call("update_group", arguments: ["group": "health", "name": "Fitness", "color": "green"])
        let category = try #require(store.load().goals.first).category
        #expect(category == "Fitness")
        #expect(throws: ToolError.self) { try tools.call("update_group", arguments: ["group": "Nope", "name": "X"]) }
        #expect(throws: ToolError.self) { try tools.call("get_project", arguments: ["project": "Nope"]) }
    }
}
