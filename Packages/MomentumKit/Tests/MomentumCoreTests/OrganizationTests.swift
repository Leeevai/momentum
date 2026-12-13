import Foundation
import Testing
@testable import MomentumCore

private func at(_ seconds: Double) -> Date { referenceNow.addingTimeInterval(seconds) }

private func named(_ name: String, category: String = "") -> Goal {
    var goal = checkInGoal()
    goal.name = name
    goal.category = category
    return goal
}

@Suite("Groups and projects: the data")
struct OrganizationDataTests {
    @Test("A file from before groups and projects loads with none, and goals in no group or project")
    func decodesOldFile() throws {
        let json = #"{"version":2,"goals":[{"id":"6B1A0C2E-7A51-4C1B-9F00-2B2D7E3C4A11","name":"Gym","category":"Health","kind":"count","target":1}],"entries":[]}"#
        let data = try DateCoding.decoder().decode(AppData.self, from: Data(json.utf8))
        let goal = try #require(data.goals.first)
        let groups = data.groups
        let projects = data.projects
        #expect(groups.isEmpty)
        #expect(projects.isEmpty)
        #expect(goal.groupID == nil)
        #expect(goal.projectID == nil)
    }

    @Test("Groups, projects and a goal's place in them survive a save and a load")
    func roundTrip() throws {
        var data = AppData(goals: [named("Write")])
        let group = data.addGroup(name: "Work", symbol: "briefcase", color: .indigo, details: "The day job", at: referenceNow)
        let project = data.addProject(name: "Launch", details: "Ship 1.0", groupID: group.id, status: .planning,
                                      dueDate: date(2026, 12, 1), at: referenceNow)
        data.setProject(project.id, forGoal: data.goals[0].id)
        let decoded = try DateCoding.decoder().decode(AppData.self, from: DateCoding.encoder().encode(data))
        let same = decoded == data
        #expect(same)
    }

    @Test("A damaged project is dropped, not the file")
    func damagedProject() throws {
        let json = #"{"version":2,"goals":[],"projects":[{"id":"not a uuid","name":5},{"id":"0C5E5B0E-2B7A-4E5A-8E8B-6C3F1A2B3C4D","name":"Kept"}]}"#
        let data = try DateCoding.decoder().decode(AppData.self, from: Data(json.utf8))
        let names = data.projects.map(\.name)
        #expect(names == ["Kept"])
    }
}

@Suite("Groups and projects: categories")
struct CategoryGroupTests {
    @Test("Each category is a group, with an id from its name that any device would give it")
    func categoryGroups() {
        let data = AppData(goals: [named("Run", category: "Health"), named("Code", category: "Work"), named("Swim", category: " health ")])
        let groups = data.allGroups()
        let names = groups.map(\.name)
        let health = GoalGroup.categoryGroupID("Health")
        let again = GoalGroup.categoryGroupID("HEALTH")
        let work = GoalGroup.categoryGroupID("Work")
        let swim = data.groupID(of: data.goals[2])
        #expect(names == ["Health", "Work"])
        #expect(groups.first?.id == health)
        #expect(again == health)
        #expect(work != health)
        #expect(swim == health)
    }

    @Test("A category's group gets an icon from its name and its first goal's color")
    func categoryGroupLook() {
        var run = named("Run", category: "Fitness")
        run.color = .green
        var swim = named("Swim", category: "Fitness")
        swim.color = .blue
        let data = AppData(goals: [run, swim, named("Sell", category: "Profit"), named("Ship", category: "Side projects")])
        let looks = data.allGroups().map { "\($0.name): \($0.symbol)" }
        let color = data.allGroups().first?.color
        #expect(looks == ["Fitness: figure.run", "Profit: folder", "Side projects: shippingbox"])
        #expect(color == .green)
    }

    @Test("An icon comes from the start of a word, so a name suggests only what it says", arguments: [
        ("Work", "briefcase"), ("Workouts", "figure.run"), ("Reading", "books.vertical"), ("Learning Rust", "graduationcap"),
        ("Mindfulness", "leaf"), ("Creative", "paintbrush"), ("Profit", "folder"), ("", "folder"),
    ])
    func suggestedSymbol(name: String, symbol: String) {
        #expect(GoalGroup.suggestedSymbol(for: name) == symbol)
    }

    @Test("Storing a category's group keeps its icon and color; a stored group keeps its own")
    func storedGroupKeepsLook() throws {
        var read = named("Read", category: "Reading")
        read.color = .orange
        var data = AppData(goals: [read])
        let id = GoalGroup.categoryGroupID("Reading")
        data.updateGroup(id) { $0.details = "Books" }
        let stored = try #require(data.storedGroup(id))
        #expect(stored.symbol == "books.vertical")
        #expect(stored.color == .orange)
        data.updateGroup(id) { $0.symbol = "star" }
        #expect(data.group(id)?.symbol == "star")
    }

    @Test("Renaming a category's group stores it under the same id and renames its goals' category")
    func renameCategoryGroup() throws {
        var data = AppData(goals: [named("Run", category: "Health"), named("Swim", category: "Health"), named("Code", category: "Work")])
        let health = GoalGroup.categoryGroupID("Health")
        data.updateGroup(health) { $0.name = "Fitness"; $0.symbol = "figure.run" }
        let stored = try #require(data.storedGroup(health))
        let categories = data.goals.map(\.category)
        let joined = data.goals.prefix(2).map(\.groupID)
        let names = data.allGroups().map(\.name)
        let stillIn = data.goals(inGroup: health).count
        #expect(stored.name == "Fitness")
        #expect(categories == ["Fitness", "Fitness", "Work"])
        #expect(joined == [health, health])
        #expect(names == ["Fitness", "Work"])
        #expect(stillIn == 2)
    }
}

@Suite("Groups and projects: changes")
struct OrganizationChangeTests {
    @Test("A goal in a project is in the project's group, with its name as category; it stays there leaving the project")
    func projectMembership() throws {
        var data = AppData(goals: [named("Write")])
        let goalID = data.goals[0].id
        let work = data.addGroup(name: "Work")
        let project = data.addProject(name: "Launch", groupID: work.id)
        data.setProject(project.id, forGoal: goalID)
        let inProject = try #require(data.goal(goalID))
        let group = data.groupID(of: inProject)
        let members = data.goals(inProject: project.id).map(\.id)
        #expect(group == work.id)
        #expect(inProject.category == "Work")
        #expect(members == [goalID])
        data.setProject(nil, forGoal: goalID)
        let left = try #require(data.goal(goalID))
        let stillWork = data.groupID(of: left)
        #expect(left.projectID == nil)
        #expect(stillWork == work.id)
    }

    @Test("Moving a project to another group moves its goals; deleting it keeps them in its group")
    func moveAndDeleteProject() throws {
        var data = AppData(goals: [named("Write")])
        let goalID = data.goals[0].id
        let work = data.addGroup(name: "Work")
        let side = data.addGroup(name: "Side projects")
        let project = data.addProject(name: "Launch", groupID: work.id)
        data.setProject(project.id, forGoal: goalID)
        data.updateProject(project.id) { $0.groupID = side.id }
        let moved = try #require(data.goal(goalID))
        let movedGroup = data.groupID(of: moved)
        #expect(movedGroup == side.id)
        #expect(moved.category == "Side projects")
        data.deleteProject(project.id)
        let kept = try #require(data.goal(goalID))
        let keptGroup = data.groupID(of: kept)
        let projects = data.projects
        #expect(projects.isEmpty)
        #expect(kept.projectID == nil)
        #expect(keptGroup == side.id)
    }

    @Test("Deleting a group keeps its goals and projects, in no group")
    func deleteGroup() throws {
        var data = AppData(goals: [named("Run", category: "Health"), named("Write")])
        let health = GoalGroup.categoryGroupID("Health")
        let project = data.addProject(name: "Marathon", groupID: health)
        data.setProject(project.id, forGoal: data.goals[1].id)
        data.deleteGroup(health)
        let groups = data.allGroups()
        let categories = data.goals.map(\.category)
        let projectGroup = data.project(project.id)?.groupID
        let ungrouped = data.goals(inGroup: nil).count
        #expect(groups.isEmpty)
        #expect(categories == ["", ""])
        #expect(projectGroup == nil)
        #expect(ungrouped == 2)
    }

    @Test("Marking a project done records when; reopening clears it")
    func projectStatus() throws {
        var data = AppData()
        let project = data.addProject(name: "Launch", at: referenceNow)
        data.setProjectStatus(project.id, .done, at: at(60))
        let done = try #require(data.project(project.id))
        #expect(done.completedAt == at(60))
        data.setProjectStatus(project.id, .active, at: at(120))
        let reopened = try #require(data.project(project.id))
        #expect(reopened.completedAt == nil)
    }

    @Test("Reordering groups puts them in that order")
    func reorderGroups() {
        var data = AppData(goals: [named("Run", category: "Health")])
        let work = data.addGroup(name: "Work")
        let health = GoalGroup.categoryGroupID("Health")
        let before = data.allGroups().map(\.name)
        data.reorderGroups([work.id, health])
        let order = data.allGroups().map(\.name)
        #expect(before == ["Health", "Work"])
        #expect(order == ["Work", "Health"])
    }

    @Test("A project's progress is its goals' together, its days left, and whether it's overdue")
    func projectProgress() throws {
        var data = AppData(goals: [named("Run"), named("Write")])
        let project = data.addProject(name: "Launch", dueDate: dayOffset(-2))
        data.setProject(project.id, forGoal: data.goals[0].id)
        data.setProject(project.id, forGoal: data.goals[1].id)
        data.log(1, for: data.goals[0].id, at: referenceNow)
        let progress = engine(data).progress(of: try #require(data.project(project.id)), now: referenceNow)
        #expect(progress.goalCount == 2)
        #expect(progress.goalsDone == 1)
        #expect(progress.fraction == 0.5)
        #expect(progress.daysLeft == -2)
        #expect(progress.isOverdue)
        data.setProjectStatus(project.id, .done)
        let done = engine(data).progress(of: try #require(data.project(project.id)), now: referenceNow)
        #expect(done.fraction == 1)
        #expect(!done.isOverdue)
    }
}
