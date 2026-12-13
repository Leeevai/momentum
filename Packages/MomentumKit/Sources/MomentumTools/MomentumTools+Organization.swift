import Foundation
import MomentumCore

/// Groups (areas such as Work or Health) and projects (finish lines made of goals), for an MCP
/// client: "make a project to launch the app in Work, due in March, with these goals".
extension MomentumTools {
    /// Runs an organization tool, or returns nil when `name` isn't one.
    func callOrganization(_ name: String, _ args: Arguments) throws -> String? {
        switch name {
        case "list_groups": return try listGroups()
        case "add_group": return try addGroup(args)
        case "update_group": return try updateGroup(args)
        case "list_projects": return try listProjects(args)
        case "get_project": return try getProject(args)
        case "add_project": return try addProject(args)
        case "update_project": return try updateProject(args)
        case "move_goal": return try moveGoal(args)
        default: return nil
        }
    }

    // MARK: - Groups

    private func listGroups() throws -> String {
        let data = try readOrganization()
        let engine = ProgressEngine(data: data, calendar: calendar)
        let now = clock()
        var sections: [String] = []
        for group in data.allGroups(includingArchived: true) {
            var lines = ["\(group.name)\(group.isArchived ? " (archived)" : "") [id: \(group.id)]"]
            if !group.details.isEmpty { lines.append("  \(group.details)") }
            lines += data.projects(inGroup: group.id).map { "  - project " + projectLine($0, engine: engine, now: now) }
            let loose = data.goals(inGroup: group.id).filter { !$0.isArchived && data.project(of: $0) == nil }
            if !loose.isEmpty { lines.append("  - goals: " + loose.map(\.name).joined(separator: ", ")) }
            sections.append(lines.joined(separator: "\n"))
        }
        let projects = data.projects(inGroup: nil)
        let loose = data.goals(inGroup: nil).filter { !$0.isArchived && data.project(of: $0) == nil }
        if !projects.isEmpty || !loose.isEmpty {
            var lines = ["In no group:"]
            lines += projects.map { "  - project " + projectLine($0, engine: engine, now: now) }
            if !loose.isEmpty { lines.append("  - goals: " + loose.map(\.name).joined(separator: ", ")) }
            sections.append(lines.joined(separator: "\n"))
        }
        return sections.isEmpty ? "No groups yet. Add one with add_group, or give goals a group." : sections.joined(separator: "\n\n")
    }

    private func addGroup(_ args: Arguments) throws -> String {
        let name = try args.required("name").trimmingCharacters(in: .whitespacesAndNewlines)
        let data = try readOrganization()
        if let existing = data.allGroups(includingArchived: true).first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            throw ToolError("There's already a group named “\(existing.name)”. Use update_group to change it.")
        }
        let color = try args.string("color").map(Self.color) ?? .gray
        let symbol = args.string("symbol") ?? GoalGroup.defaultSymbol
        let details = args.string("details") ?? ""
        let now = clock()
        try writeOrganization { _ = $0.addGroup(name: name, symbol: symbol, color: color, details: details, at: now) }
        return "Added the group “\(name)”."
    }

    private func updateGroup(_ args: Arguments) throws -> String {
        let data = try readOrganization()
        let group = try resolveGroup(args.required("group"), in: data)
        var notes: [String] = []
        let name = args.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty, name != group.name { notes.append("renamed to “\(name)”") }
        let color = try args.string("color").map(Self.color)
        if let color { notes.append("color \(color.rawValue)") }
        let symbol = args.string("symbol")
        if symbol != nil { notes.append("new icon") }
        let details = args.string("details")
        if details != nil { notes.append("details updated") }
        let archived = args.bool("archived")
        if let archived { notes.append(archived ? "archived" : "restored") }
        guard !notes.isEmpty else { return "Nothing to change on “\(group.name)”." }
        let now = clock()
        try writeOrganization { data in
            data.updateGroup(group.id) { edited in
                if let name, !name.isEmpty { edited.name = name }
                if let color { edited.color = color }
                if let symbol, !symbol.isEmpty { edited.symbol = symbol }
                if let details { edited.details = details }
                if let archived { edited.archivedAt = archived ? now : nil }
            }
        }
        return "Updated the group “\(name.flatMap { $0.isEmpty ? nil : $0 } ?? group.name)”: \(notes.joined(separator: ", "))."
    }

    // MARK: - Projects

    private func listProjects(_ args: Arguments) throws -> String {
        let data = try readOrganization()
        let engine = ProgressEngine(data: data, calendar: calendar)
        let now = clock()
        let group = try args.string("group").map { try resolveGroup($0, in: data) }
        let includeDone = args.bool("include_done") ?? true
        let includeArchived = args.bool("include_archived") ?? false
        let projects = data.projects.filter { project in
            (group == nil || project.groupID == group?.id) && (includeDone || project.status != .done)
                && (includeArchived || !project.isArchived)
        }
        guard !projects.isEmpty else { return "No projects\(group.map { " in “\($0.name)”" } ?? ""). Add one with add_project." }
        return projects.map { "- " + projectLine($0, engine: engine, now: now) }.joined(separator: "\n")
    }

    private func getProject(_ args: Arguments) throws -> String {
        let data = try readOrganization()
        let project = try resolveProject(args.required("project"), in: data)
        let engine = ProgressEngine(data: data, calendar: calendar)
        let now = clock()
        let progress = engine.progress(of: project, now: now)
        var lines = ["\(project.name): \(project.status.title)\(project.isArchived ? ", archived" : "")"]
        if let group = project.groupID.flatMap(data.group) { lines.append("Group: \(group.name)") }
        if !project.details.isEmpty { lines.append("Outcome: \(project.details)") }
        if let start = project.startDate { lines.append("Started: \(dayText(start))") }
        if let due = project.dueDate {
            let left = progress.daysLeft.map { $0 < 0 ? ", \(-$0) days late" : ", \($0) days left" } ?? ""
            lines.append("Due: \(dayText(due))\(project.status == .done ? "" : left)")
        }
        lines.append("Progress: \(percent(progress.fraction)), \(progress.goalsDone) of \(progress.goalCount) goals done for now")
        let goals = data.goals(inProject: project.id)
        if !goals.isEmpty {
            lines.append("Goals:")
            lines += goals.map { goal in
                let amount = goal.progressText(engine.currentAmount(for: goal, now: now), target: engine.target(for: goal))
                return "- \(goal.name): \(goal.targetDescription); now \(amount)\(goal.isArchived ? " (archived)" : "") [id: \(goal.id)]"
            }
        }
        if !project.notes.isEmpty { lines.append("Notes:\n\(project.notes)") }
        if !project.links.isEmpty {
            lines.append("Links:")
            lines += project.links.map { "- \($0.displayTitle): \($0.url.absoluteString)" }
        }
        lines.append("Color: \(project.color.rawValue). Symbol: \(project.symbol). id: \(project.id)")
        return lines.joined(separator: "\n")
    }

    private func addProject(_ args: Arguments) throws -> String {
        let name = try args.required("name").trimmingCharacters(in: .whitespacesAndNewlines)
        let data = try readOrganization()
        if let existing = data.projects.first(where: { !$0.isArchived && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            throw ToolError("There's already a project named “\(existing.name)”. Use update_project to change it.")
        }
        let group = try args.string("group").flatMap { $0.isEmpty ? nil : try resolveGroup($0, in: data) }
        let status = try args.string("status").map(Self.status) ?? .active
        let start = try args.string("start").map(parseDay)
        let due = try args.string("due").map(parseDay)
        let color = try args.string("color").map(Self.color) ?? GoalColor.suggested(besides: data.goals)
        let symbol = args.string("symbol") ?? Project.defaultSymbol
        let details = args.string("details") ?? ""
        let notes = args.string("notes") ?? ""
        let goals = try (args.strings("goals") ?? []).map { try resolveGoal($0, in: data) }
        let now = clock()
        try writeOrganization { data in
            let project = data.addProject(name: name, details: details, groupID: group?.id, symbol: symbol, color: color,
                                          status: status, startDate: start, dueDate: due, at: now)
            if !notes.isEmpty { data.updateProject(project.id, at: now) { $0.notes = notes } }
            for goal in goals { data.setProject(project.id, forGoal: goal.id) }
        }
        let placed = group.map { " in “\($0.name)”" } ?? ""
        let with = goals.isEmpty ? "" : ", with \(goals.map { "“\($0.name)”" }.joined(separator: ", "))"
        return "Added the project “\(name)”\(placed)\(with)."
    }

    private func updateProject(_ args: Arguments) throws -> String {
        let data = try readOrganization()
        let project = try resolveProject(args.required("project"), in: data)
        var notes: [String] = []
        let name = args.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty, name != project.name { notes.append("renamed to “\(name)”") }
        let details = args.string("details")
        if details != nil { notes.append("outcome updated") }
        let newNotes = args.string("notes")
        if newNotes != nil { notes.append("notes replaced") }
        let appended = args.string("append_notes")
        if appended != nil { notes.append("notes added") }
        // "" takes it out of its group.
        let groupText = args.string("group")
        let group = try groupText.flatMap { $0.isEmpty ? nil : try resolveGroup($0, in: data) }
        if let groupText { notes.append(groupText.isEmpty ? "in no group" : "moved to “\(group?.name ?? "")”") }
        let status = try args.string("status").map(Self.status)
        if let status { notes.append("status \(status.title.lowercased())") }
        let startText = args.string("start")
        let start = try startText.flatMap { $0.isEmpty ? nil : try parseDay($0) }
        if let startText { notes.append(startText.isEmpty ? "start cleared" : "starts \(startText)") }
        let dueText = args.string("due")
        let due = try dueText.flatMap { $0.isEmpty ? nil : try parseDay($0) }
        if let dueText { notes.append(dueText.isEmpty ? "due date cleared" : "due \(dueText)") }
        let color = try args.string("color").map(Self.color)
        if let color { notes.append("color \(color.rawValue)") }
        let symbol = args.string("symbol")
        if symbol != nil { notes.append("new icon") }
        let link = try args.string("add_link").map(Self.webLink)
        if let link { notes.append("link added") }
        let archived = args.bool("archived")
        if let archived { notes.append(archived ? "archived" : "restored") }
        guard !notes.isEmpty else { return "Nothing to change on “\(project.name)”." }
        let now = clock()
        try writeOrganization { data in
            data.updateProject(project.id, at: now) { edited in
                if let name, !name.isEmpty { edited.name = name }
                if let details { edited.details = details }
                if let newNotes { edited.notes = newNotes }
                if let appended, !appended.isEmpty { edited.notes = edited.notes.isEmpty ? appended : edited.notes + "\n" + appended }
                if groupText != nil { edited.groupID = group?.id }
                if let status { edited.status = status }
                if startText != nil { edited.startDate = start }
                if dueText != nil { edited.dueDate = due }
                if let color { edited.color = color }
                if let symbol, !symbol.isEmpty { edited.symbol = symbol }
                if let link { edited.links.append(link) }
                if let archived { edited.archivedAt = archived ? now : nil }
            }
        }
        return "Updated “\(name.flatMap { $0.isEmpty ? nil : $0 } ?? project.name)”: \(notes.joined(separator: ", "))."
    }

    // MARK: - A goal's place

    private func moveGoal(_ args: Arguments) throws -> String {
        let data = try readOrganization()
        let goal = try resolveGoal(args.required("goal"), in: data)
        let projectText = args.string("project")
        let groupText = args.string("group")
        switch (projectText, groupText) {
        case (let project?, _):
            if project.isEmpty {
                try writeOrganization { $0.setProject(nil, forGoal: goal.id) }
                return "Took “\(goal.name)” out of its project; it stays in the project's group."
            }
            let target = try resolveProject(project, in: data)
            try writeOrganization { $0.setProject(target.id, forGoal: goal.id) }
            return "Put “\(goal.name)” in the project “\(target.name)”."
        case (nil, let group?):
            let target = try group.isEmpty ? nil : resolveGroup(group, in: data)
            try writeOrganization { $0.setGroup(target?.id, forGoal: goal.id) }
            return target.map { "Put “\(goal.name)” in the group “\($0.name)”." } ?? "Took “\(goal.name)” out of its group."
        case (nil, nil):
            throw ToolError("Give a project or a group to move the goal to (\"\" for none).")
        }
    }

    // MARK: - Finding groups and projects

    /// A group by id, exact name or a unique part of its name; the categories' groups included.
    func resolveGroup(_ query: String, in data: AppData) throws -> GoalGroup {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = data.allGroups(includingArchived: true)
        if let id = UUID(uuidString: text), let group = groups.first(where: { $0.id == id }) { return group }
        if let exact = groups.first(where: { $0.name.localizedCaseInsensitiveCompare(text) == .orderedSame }) { return exact }
        let matches = groups.filter { $0.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if matches.count == 1, let group = matches.first { return group }
        throw ToolError(matches.isEmpty
            ? "No group matches “\(text)”. Its groups: \(groups.map { "“\($0.name)”" }.joined(separator: ", ")). Add one with add_group."
            : "“\(text)” matches several groups: \(matches.map { "“\($0.name)”" }.joined(separator: ", ")).")
    }

    /// A project by id, exact name or a unique part of its name; active ones first.
    func resolveProject(_ query: String, in data: AppData) throws -> Project {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text), let project = data.project(id) { return project }
        let ordered = data.projects.filter { !$0.isArchived } + data.projects.filter(\.isArchived)
        if let exact = ordered.first(where: { $0.name.localizedCaseInsensitiveCompare(text) == .orderedSame }) { return exact }
        let matches = ordered.filter { $0.name.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if matches.count == 1, let project = matches.first { return project }
        throw ToolError(matches.isEmpty
            ? "No project matches “\(text)”. Use list_projects to see them, or add_project."
            : "“\(text)” matches several projects: \(matches.map { "“\($0.name)”" }.joined(separator: ", ")).")
    }

    // MARK: - Pieces

    private func projectLine(_ project: Project, engine: ProgressEngine, now: Date) -> String {
        let progress = engine.progress(of: project, now: now)
        var text = "\(project.name) (\(project.status.title.lowercased())): \(percent(progress.fraction)), "
            + "\(progress.goalsDone) of \(progress.goalCount) goals done for now"
        if let due = project.dueDate, project.status != .done {
            text += ", due \(dayText(due))"
            if progress.isOverdue { text += " (late)" }
        }
        if project.isArchived { text += ", archived" }
        return text + " [id: \(project.id)]"
    }

    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    private func dayText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
    }

    private func readOrganization() throws -> AppData { try storage.read() }

    private func writeOrganization(_ change: (inout AppData) -> Void) throws {
        let result = try storage.change(change)
        guard result.after != result.before else {
            throw ToolError("Nothing was saved: the change made no difference, or the data couldn't be read.")
        }
    }

    static func status(_ text: String) throws -> ProjectStatus {
        guard let status = ProjectStatus(rawValue: text.lowercased()) else {
            throw ToolError("status must be one of: \(ProjectStatus.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return status
    }

    static func webLink(_ text: String) throws -> GoalLink {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme, ["http", "https"].contains(scheme.lowercased()) else {
            throw ToolError("A link must start with http:// or https://.")
        }
        return GoalLink(title: url.host() ?? trimmed, url: url)
    }
}
