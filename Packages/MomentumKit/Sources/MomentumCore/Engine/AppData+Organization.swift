import Foundation

// MARK: - Finding groups and projects

extension AppData {
    /// A group as stored (made, or edited from a category's group).
    public func storedGroup(_ id: UUID) -> GoalGroup? { groups.first { $0.id == id } }

    public func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    /// Every group, in order: those stored, and one for each category that no stored group stands
    /// for yet, placed where its first goal comes in the goals' order, with an icon its name suggests
    /// and its first goal's color. Archived ones only when asked.
    public func allGroups(includingArchived: Bool = false) -> [GoalGroup] {
        var result = groups.filter { includingArchived || !$0.isArchived }
        var known = Set(groups.map(\.id))
        for (index, goal) in goals.enumerated() {
            let category = goal.category.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !category.isEmpty else { continue }
            let id = GoalGroup.categoryGroupID(category)
            // Only a goal its category places: one in a project or a stored group is there instead.
            guard groupID(of: goal) == id, known.insert(id).inserted else { continue }
            result.append(GoalGroup(id: id, name: category, symbol: GoalGroup.suggestedSymbol(for: category), color: goal.color,
                                    sortOrder: Double(index), createdAt: goal.createdAt))
        }
        return result.sorted(by: Self.ordered)
    }

    /// A group by id: a stored one, or the one a category makes.
    public func group(_ id: UUID) -> GoalGroup? {
        storedGroup(id) ?? allGroups(includingArchived: true).first { $0.id == id }
    }

    /// The group a goal is in: its project's, else its own, else its category's; nil for none.
    public func groupID(of goal: Goal) -> UUID? {
        if let projectID = goal.projectID, let project = project(projectID) { return project.groupID }
        if let id = goal.groupID, storedGroup(id) != nil { return id }
        let category = goal.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return category.isEmpty ? nil : GoalGroup.categoryGroupID(category)
    }

    /// The project a goal serves, if it still exists.
    public func project(of goal: Goal) -> Project? {
        goal.projectID.flatMap(project)
    }

    /// A project's goals, in the goals' order.
    public func goals(inProject id: UUID) -> [Goal] {
        guard project(id) != nil else { return [] }
        return goals.filter { $0.projectID == id }
    }

    /// The goals in a group (nil: in none), those in its projects included.
    public func goals(inGroup id: UUID?) -> [Goal] {
        goals.filter { groupID(of: $0) == id }
    }

    /// A group's projects (nil: those in none), in order.
    public func projects(inGroup id: UUID?) -> [Project] {
        projects.filter { $0.groupID == id }.sorted(by: Self.ordered)
    }

    static func ordered<T: OrganizationRecord & Identifiable>(_ lhs: T, _ rhs: T) -> Bool where T.ID == UUID {
        (lhs.sortOrder, lhs.createdAt, lhs.id.uuidString) < (rhs.sortOrder, rhs.createdAt, rhs.id.uuidString)
    }
}

// MARK: - Changing groups

extension AppData {
    @discardableResult
    public mutating func addGroup(name: String, symbol: String = GoalGroup.defaultSymbol, color: GoalColor = .gray,
                                  details: String = "", at now: Date = .now) -> GoalGroup {
        let order = (allGroups(includingArchived: true).map(\.sortOrder).max() ?? -1) + 1
        let group = GoalGroup(name: Self.cleanName(name, fallback: "New Group"), symbol: symbol, color: color, details: details,
                              sortOrder: order, createdAt: now)
        groups.append(group)
        return group
    }

    /// Stores a category's group, so it can be edited and goals can join it by id. Returns
    /// whether the group exists (stored already, or a category's).
    @discardableResult
    mutating func storeGroup(_ id: UUID) -> Bool {
        if storedGroup(id) != nil { return true }
        guard let group = allGroups(includingArchived: true).first(where: { $0.id == id }) else { return false }
        groups.append(group)
        return true
    }

    /// Edits a group. Renaming it renames the category of every goal in it, so the Focus filter
    /// and older versions of the app still group them together.
    public mutating func updateGroup(_ id: UUID, _ change: (inout GoalGroup) -> Void) {
        let members = goals.filter { groupID(of: $0) == id }.map(\.id)
        guard storeGroup(id), let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let previousName = groups[index].name
        change(&groups[index])
        groups[index].id = id
        groups[index].name = Self.cleanName(groups[index].name, fallback: previousName)
        let name = groups[index].name
        // Goals not in a project join by id now, so the new name doesn't move them to another
        // category's group.
        let direct = Set(members.filter { goalID in
            guard let goal = goal(goalID) else { return false }
            return goal.projectID.flatMap(project) == nil
        })
        for goalID in members {
            let joins = direct.contains(goalID)
            updateGoal(goalID) { goal in
                if joins { goal.groupID = id }
                goal.category = name
            }
        }
    }

    /// Removes a group. Its goals, projects and notes stay, in no group.
    public mutating func deleteGroup(_ id: UUID) {
        let members = goals.filter { groupID(of: $0) == id }.map(\.id)
        for index in projects.indices where projects[index].groupID == id {
            projects[index].groupID = nil
        }
        for index in notes.indices where notes[index].groupID == id {
            notes[index].groupID = nil
        }
        for goalID in members {
            updateGoal(goalID) { goal in
                if goal.groupID == id { goal.groupID = nil }
                goal.category = ""
            }
        }
        groups.removeAll { $0.id == id }
    }

    public mutating func archiveGroup(_ id: UUID, at now: Date = .now) {
        updateGroup(id) { $0.archivedAt = now }
    }

    public mutating func unarchiveGroup(_ id: UUID) {
        updateGroup(id) { $0.archivedAt = nil }
    }

    /// Puts the groups in this order; groups not listed keep their place after them.
    public mutating func reorderGroups(_ ids: [UUID]) {
        for (index, id) in ids.enumerated() where storeGroup(id) {
            if let position = groups.firstIndex(where: { $0.id == id }), groups[position].sortOrder != Double(index) {
                groups[position].sortOrder = Double(index)
            }
        }
        let rest = groups.filter { !ids.contains($0.id) }.sorted(by: Self.ordered)
        for (offset, group) in rest.enumerated() {
            if let position = groups.firstIndex(where: { $0.id == group.id }), groups[position].sortOrder < Double(ids.count) {
                groups[position].sortOrder = Double(ids.count + offset)
            }
        }
        groups.sort(by: Self.ordered)
    }
}

// MARK: - Changing projects

extension AppData {
    @discardableResult
    public mutating func addProject(name: String, details: String = "", groupID: UUID? = nil, symbol: String = Project.defaultSymbol,
                                    color: GoalColor = .blue, status: ProjectStatus = .active, startDate: Date? = nil,
                                    dueDate: Date? = nil, at now: Date = .now) -> Project {
        let group = groupID.flatMap { storeGroup($0) ? $0 : nil }
        let order = (projects(inGroup: group).map(\.sortOrder).max() ?? -1) + 1
        let project = Project(name: Self.cleanName(name, fallback: "New Project"), details: details, groupID: group, symbol: symbol,
                              color: color, status: status, startDate: startDate, dueDate: dueDate, sortOrder: order,
                              createdAt: now, completedAt: status == .done ? now : nil)
        projects.append(project)
        return project
    }

    /// Edits a project. Marking it done records when; moving it to another group moves its goals.
    public mutating func updateProject(_ id: UUID, at now: Date = .now, _ change: (inout Project) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let previous = projects[index]
        var project = previous
        change(&project)
        project.id = id
        project.name = Self.cleanName(project.name, fallback: previous.name)
        if project.status == .done {
            if previous.status != .done || project.completedAt == nil { project.completedAt = project.completedAt ?? now }
        } else {
            project.completedAt = nil
        }
        if project.groupID != previous.groupID, let group = project.groupID, !storeGroup(group) {
            project.groupID = nil
        }
        guard let position = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[position] = project
        if project.groupID != previous.groupID {
            let name = project.groupID.flatMap { self.group($0)?.name } ?? ""
            for goalID in goals.filter({ $0.projectID == id }).map(\.id) {
                updateGoal(goalID) { $0.groupID = project.groupID; $0.category = name }
            }
        }
    }

    public mutating func setProjectStatus(_ id: UUID, _ status: ProjectStatus, at now: Date = .now) {
        updateProject(id, at: now) { $0.status = status }
    }

    public mutating func archiveProject(_ id: UUID, at now: Date = .now) {
        updateProject(id, at: now) { $0.archivedAt = now }
    }

    public mutating func unarchiveProject(_ id: UUID) {
        updateProject(id) { $0.archivedAt = nil }
    }

    /// Removes a project. Its goals and notes stay, in the project's group.
    public mutating func deleteProject(_ id: UUID) {
        guard let project = project(id) else { return }
        for goalID in goals.filter({ $0.projectID == id }).map(\.id) {
            updateGoal(goalID) { $0.projectID = nil; $0.groupID = project.groupID }
        }
        for index in notes.indices where notes[index].projectID == id {
            notes[index].projectID = nil
            notes[index].groupID = project.groupID
        }
        projects.removeAll { $0.id == id }
        boardCards.removeAll { $0.id == id }
    }

    /// Puts the projects in this order; projects not listed keep their place after them.
    public mutating func reorderProjects(_ ids: [UUID]) {
        for (index, id) in ids.enumerated() {
            if let position = projects.firstIndex(where: { $0.id == id }), projects[position].sortOrder != Double(index) {
                projects[position].sortOrder = Double(index)
            }
        }
        projects.sort(by: Self.ordered)
    }
}

// MARK: - Where a goal belongs

extension AppData {
    /// Puts a goal straight in a group (nil: none), taking it out of any project. Its category
    /// becomes the group's name, so the Focus filter and older versions group it the same.
    public mutating func setGroup(_ groupID: UUID?, forGoal goalID: UUID) {
        let group = groupID.flatMap { storeGroup($0) ? $0 : nil }
        let name = group.flatMap { self.group($0)?.name } ?? ""
        updateGoal(goalID) { goal in
            goal.projectID = nil
            goal.groupID = group
            goal.category = name
        }
    }

    /// Puts a goal in a project, and so in the project's group. With nil it leaves its project
    /// and stays in that project's group.
    public mutating func setProject(_ projectID: UUID?, forGoal goalID: UUID) {
        guard let goal = goal(goalID) else { return }
        guard let projectID, let project = project(projectID) else {
            let group = groupID(of: goal).flatMap { storeGroup($0) ? $0 : nil }
            updateGoal(goalID) { $0.projectID = nil; $0.groupID = group }
            return
        }
        let name = project.groupID.flatMap { self.group($0)?.name } ?? ""
        updateGoal(goalID) { goal in
            goal.projectID = projectID
            goal.groupID = project.groupID
            goal.category = name
        }
    }

    /// A trimmed name, or `fallback` when nothing is left.
    static func cleanName(_ name: String, fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}

// MARK: - Project progress

extension ProgressEngine {
    /// How a project is going.
    public struct ProjectProgress: Equatable, Sendable {
        /// Its goals, archived ones aside.
        public var goalCount: Int
        /// Those done for now (today's, this week's or overall, by each goal's period).
        public var goalsDone: Int
        /// Its goals' progress together, 0 to 1: each goal's share of its target for now, on
        /// average; 1 once the project is done.
        public var fraction: Double
        /// Days until it's due, negative once past; nil without a due date.
        public var daysLeft: Int?
        public var isOverdue: Bool
    }

    public func progress(of project: Project, now: Date) -> ProjectProgress {
        let goals = data.goals(inProject: project.id).filter { !$0.isArchived }
        let done = goals.filter { isComplete($0, now: now) }.count
        let shares = goals.map { min(1, max(0, progress(for: $0, now: now))) }
        let fraction = project.status == .done ? 1 : (shares.isEmpty ? 0 : shares.reduce(0, +) / Double(shares.count))
        let daysLeft = project.dueDate.flatMap { calendar.dateComponents([.day], from: startOfDay(now), to: startOfDay($0)).day }
        return ProjectProgress(goalCount: goals.count, goalsDone: done, fraction: fraction, daysLeft: daysLeft,
                               isOverdue: project.status != .done && (daysLeft ?? 0) < 0)
    }
}
