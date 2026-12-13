import Foundation
import MomentumCore

/// A tool call that couldn't be carried out, with what to tell the caller.
public struct ToolError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// One tool as MCP describes it.
public struct ToolDefinition: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue
    /// Reads only: an MCP client may run it without asking.
    public let readOnly: Bool
}

/// Momentum's data, read and changed for an MCP client: Claude, asked to "log 30 minutes on Git
/// Course". Every change is stamped for sync, as the app's own saves are (see `MomentumStorage`).
public final class MomentumTools: Sendable {
    let storage: MomentumStorage
    let calendar: Calendar
    let clock: @Sendable () -> Date

    public init(storage: MomentumStorage, calendar: Calendar = .current, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.storage = storage
        self.calendar = calendar
        self.clock = clock
    }

    /// Over a data file, through `FileStore`.
    public convenience init(store: FileStore, calendar: Calendar = .current, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.init(storage: FileStorage(store: store), calendar: calendar, clock: clock)
    }

    /// Runs a tool and returns its answer as text.
    public func call(_ name: String, arguments: JSONValue) throws -> String {
        let args = Arguments(arguments)
        switch name {
        case "list_goals": return try listGoals(args)
        case "get_goal": return try getGoal(args)
        case "today": return try today()
        case "list_entries": return try listEntries(args)
        case "add_goal": return try addGoal(args)
        case "update_goal": return try updateGoal(args)
        case "archive_goal": return try archiveGoal(args)
        case "log_progress": return try logProgress(args)
        case "add_milestone": return try addMilestone(args)
        case "complete_milestone": return try completeMilestone(args)
        case "add_link": return try addLink(args)
        default:
            if let text = try callOrganization(name, args) { return text }
            if let text = try callWorkspace(name, args) { return text }
            throw ToolError("There's no tool named \(name).")
        }
    }

    // MARK: - Reading

    private func listGoals(_ args: Arguments) throws -> String {
        let data = try readData()
        let engine = ProgressEngine(data: data, calendar: calendar)
        let now = clock()
        let includeArchived = args.bool("include_archived") ?? false
        let category = args.string("group") ?? args.string("category")
        let groupName = { (goal: Goal) in data.groupID(of: goal).flatMap(data.group)?.name ?? "" }
        let goals = data.goals.filter { goal in
            (includeArchived || !goal.isArchived)
                && (category.map { groupName(goal).localizedCaseInsensitiveCompare($0) == .orderedSame } ?? true)
        }
        guard !goals.isEmpty else {
            return category.map { "No goals in “\($0)”." } ?? "No goals yet. Add one with add_goal."
        }
        var sections: [(name: String, lines: [String])] = []
        for goal in goals {
            let name = groupName(goal).isEmpty ? "No group" : groupName(goal)
            let project = data.project(of: goal).map { " (project: \($0.name))" } ?? ""
            let line = "- " + summary(of: goal, engine: engine, now: now) + project
            if let index = sections.firstIndex(where: { $0.name == name }) {
                sections[index].lines.append(line)
            } else {
                sections.append((name, [line]))
            }
        }
        return sections.map { "\($0.name):\n" + $0.lines.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    private func getGoal(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        let engine = ProgressEngine(data: data, calendar: calendar)
        let now = clock()
        var lines = ["\(goal.name) (\(goal.kind.title.lowercased())): \(goal.targetDescription)"]
        if goal.isArchived { lines.append("Archived.") }
        if !goal.category.isEmpty { lines.append("Category: \(goal.category)") }
        if !goal.details.isEmpty { lines.append("Details: \(goal.details)") }
        lines.append("Color: \(goal.color.rawValue). Symbol: \(goal.symbol).")
        if let deadline = goal.deadline { lines.append("Deadline: \(day(deadline))") }
        if goal.effectivePeriod == .daily, goal.weekdays.count < 7 {
            lines.append("On: \(Self.weekdayNames(goal.weekdays))")
        }
        lines.append("\(periodLabel(goal)): \(progress(of: goal, engine: engine, now: now))")
        let streak = engine.streak(for: goal, now: now)
        if streak.best > 0 { lines.append("Streak: \(streak.current) \(streak.unit)s (best \(streak.best))") }
        if let book = goal.currentBook {
            let kind = goal.follows?.title ?? "Book"
            let position = book.totalPages.map { "\(book.currentPage) of \($0)" } ?? "\(book.currentPage)"
            lines.append("\(kind) in progress: \(book.title) (at \(position))")
        }
        if !goal.milestones.isEmpty {
            lines.append("Milestones:")
            lines += goal.milestones.map { milestone in
                let due = milestone.dueDate.map { ", due \(day($0))" } ?? ""
                return "- [\(milestone.isDone ? "x" : " ")] \(milestone.title)\(due) [id: \(milestone.id)]"
            }
        }
        if !goal.links.isEmpty {
            lines.append("Links:")
            lines += goal.links.map { "- \($0.displayTitle): \($0.url.absoluteString)" }
        }
        let entries = data.entries.filter { $0.goalID == goal.id }.sorted { $0.date > $1.date }.prefix(10)
        if !entries.isEmpty {
            lines.append("Latest entries:")
            lines += entries.map { "- \(moment($0.date)): \(amountText($0.amount, for: goal))\($0.note.isEmpty ? "" : " — \($0.note)")" }
        }
        lines.append("id: \(goal.id)")
        return lines.joined(separator: "\n")
    }

    private func today() throws -> String {
        let data = try readData()
        let engine = ProgressEngine(data: data, calendar: calendar)
        let now = clock()
        let goals = engine.todayGoals(now: now)
        let summary = engine.todaySummary(now: now)
        var lines = ["Today, \(day(now)): \(summary.done) of \(summary.total) done."]
        lines += goals.map { "- " + self.summary(of: $0, engine: engine, now: now) }
        if let session = data.session, let goal = data.goal(session.goalID) {
            let state = session.isRunning ? "Focusing on" : "Paused on"
            lines.append("\(state) \(goal.name): \(Formatting.duration(session.elapsed(at: now))) so far.")
        }
        return lines.joined(separator: "\n")
    }

    private func listEntries(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try args.string("goal").map { try resolveGoal($0, in: data) }
        let days = max(1, min(366, Int(args.number("days") ?? 7)))
        let since = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: clock())) ?? .distantPast
        let entries = data.entries
            .filter { $0.date >= since && (goal == nil || $0.goalID == goal?.id) }
            .sorted { $0.date > $1.date }
        guard !entries.isEmpty else { return "No entries in the last \(days) days." }
        let shown = entries.prefix(100).compactMap { entry -> String? in
            guard let goal = data.goal(entry.goalID) else { return nil }
            let note = entry.note.isEmpty ? "" : " — \(entry.note)"
            return "- \(moment(entry.date)) \(goal.name): \(amountText(entry.amount, for: goal))\(note)"
        }
        let more = entries.count > 100 ? "\n(\(entries.count - 100) older entries not shown)" : ""
        return shown.joined(separator: "\n") + more
    }

    // MARK: - Changing goals

    private func addGoal(_ args: Arguments) throws -> String {
        let name = try args.required("name").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ToolError("A goal needs a name.") }
        let data = try readData()
        if let existing = data.goals.first(where: { !$0.isArchived && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            throw ToolError("There's already a goal named “\(existing.name)”. Use update_goal to change it.")
        }
        guard let kind = GoalKind(rawValue: try args.required("kind").lowercased()) else {
            throw ToolError("kind must be one of: \(GoalKind.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let period = try args.string("period").map(Self.period) ?? (kind == .books ? .yearly : kind == .milestones ? .total : .daily)
        var target = 0.0
        if kind != .milestones {
            guard let value = args.number("target"), value.isFinite, value > 0 else {
                throw ToolError("A \(kind.rawValue) goal needs a positive target\(kind == .time ? " in minutes" : "").")
            }
            target = kind == .time ? value * 60 : value
        }
        let color = try args.string("color").map(Self.color) ?? GoalColor.suggested(besides: data.goals)
        let milestones = (args.strings("milestones") ?? []).filter { !$0.isEmpty }.map { Milestone(title: $0) }
        let project = try args.string("project").flatMap { $0.isEmpty ? nil : try resolveProject($0, in: data) }
        let group = try args.string("group").flatMap { $0.isEmpty ? nil : try resolveGroup($0, in: data) }
        let goal = Goal(
            name: name,
            symbol: args.string("symbol"),
            color: color,
            category: args.string("category") ?? "",
            details: args.string("details") ?? "",
            kind: kind,
            unit: args.string("unit") ?? "",
            period: period,
            target: target,
            weekdays: try args.strings("weekdays").map(Self.weekdays) ?? Set(1...7),
            deadline: try args.string("deadline").map(parseDay),
            milestones: milestones,
            createdAt: clock()
        )
        try write { data in
            data.upsert(goal)
            if let project { data.setProject(project.id, forGoal: goal.id) } else if let group { data.setGroup(group.id, forGoal: goal.id) }
        }
        let place = project.map { " in the project “\($0.name)”" } ?? group.map { " in “\($0.name)”" } ?? ""
        return "Added “\(goal.name)”\(place): \(goal.targetDescription). [id: \(goal.id)]"
    }

    private func updateGoal(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        var changed = goal
        var notes: [String] = []
        if let name = args.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != goal.name {
            changed.name = name; notes.append("renamed to “\(name)”")
        }
        if let value = args.number("target") {
            guard goal.kind != .milestones else { throw ToolError("A milestones goal's target is its milestones; add or complete those instead.") }
            guard value.isFinite, value > 0 else { throw ToolError("The target must be a positive number.") }
            changed.target = goal.kind == .time ? value * 60 : value
            notes.append("target set")
        }
        if let period = try args.string("period").map(Self.period) { changed.period = period; notes.append("period \(period.rawValue)") }
        if let unit = args.string("unit") { changed.unit = unit; notes.append("unit “\(unit)”") }
        if let category = args.string("category") { changed.category = category; notes.append(category.isEmpty ? "category cleared" : "category “\(category)”") }
        if let details = args.string("details") { changed.details = details; notes.append("details updated") }
        if let color = try args.string("color").map(Self.color) { changed.color = color; notes.append("color \(color.rawValue)") }
        if let symbol = args.string("symbol"), !symbol.isEmpty { changed.symbol = symbol; notes.append("symbol \(symbol)") }
        if let weekdays = try args.strings("weekdays").map(Self.weekdays) { changed.weekdays = weekdays; notes.append("on \(Self.weekdayNames(weekdays))") }
        if let deadline = args.string("deadline") {
            changed.deadline = deadline.isEmpty ? nil : try parseDay(deadline)
            notes.append(deadline.isEmpty ? "deadline cleared" : "deadline \(deadline)")
        }
        guard !notes.isEmpty else { return "Nothing to change on “\(goal.name)”." }
        try write { $0.updateGoal(goal.id) { $0 = changed } }
        return "Updated “\(changed.name)”: \(notes.joined(separator: ", ")). Now \(changed.targetDescription)."
    }

    private func archiveGoal(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        let now = clock()
        if args.bool("restore") == true {
            guard goal.isArchived else { return "“\(goal.name)” isn't archived." }
            try write { $0.unarchiveGoal(goal.id) }
            return "Restored “\(goal.name)”."
        }
        guard !goal.isArchived else { return "“\(goal.name)” is already archived." }
        try write { $0.archiveGoal(goal.id, at: now) }
        return "Archived “\(goal.name)”. Its history is kept; restore it with archive_goal and restore: true."
    }

    // MARK: - Progress

    private func logProgress(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        guard let value = args.number("amount"), value.isFinite, value != 0 else {
            throw ToolError("amount must be a number other than 0 (negative to correct).")
        }
        let date = try moment(args.string("date"))
        let note = args.string("note") ?? ""
        let duration = args.number("duration_minutes").flatMap { $0 > 0 && $0.isFinite ? $0 * 60 : nil }
        switch goal.kind {
        case .milestones:
            throw ToolError("“\(goal.name)” counts milestones: use complete_milestone.")
        case .books:
            guard let book = goal.currentBook else {
                throw ToolError("“\(goal.name)” has no book in progress to log pages in. Add one in the app first.")
            }
            try write { $0.logPages(Int(value.rounded()), in: book.id, of: goal.id, at: date, note: note) }
        case .time:
            try write { $0.logReading(value * 60, for: goal.id, at: date, note: note) }
        case .count, .amount:
            try write { $0.logReading(value, for: goal.id, at: date, note: note, duration: duration) }
        }
        let after = try readData()
        let engine = ProgressEngine(data: after, calendar: calendar)
        let updated = after.goal(goal.id) ?? goal
        let logged = goal.kind == .time ? Formatting.duration(value * 60) : amountText(value, for: goal)
        return "Logged \(logged) on “\(goal.name)”. \(periodLabel(updated)): \(progress(of: updated, engine: engine, now: clock()))."
    }

    private func addMilestone(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        let title = try args.required("title").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw ToolError("A milestone needs a title.") }
        let due = try args.string("due").map(parseDay)
        try write { $0.addMilestone(title, dueDate: due, to: goal.id) }
        return "Added the milestone “\(title)” to “\(goal.name)”\(due.map { ", due \(day($0))" } ?? "")."
    }

    private func completeMilestone(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        let query = try args.required("milestone")
        let undo = args.bool("undo") ?? false
        let milestone: Milestone
        if let id = UUID(uuidString: query), let found = goal.milestones.first(where: { $0.id == id }) {
            milestone = found
        } else {
            let matches = goal.milestones.filter { $0.title.localizedCaseInsensitiveContains(query) }
            let exact = matches.filter { $0.title.localizedCaseInsensitiveCompare(query) == .orderedSame }
            // Several matches: the ones still to change. One match is it, done or not, so asking
            // twice says it's already done rather than that nothing matches.
            let open = matches.filter { $0.isDone == undo }
            let candidates = !exact.isEmpty ? exact : (matches.count == 1 ? matches : open)
            guard candidates.count == 1, let only = candidates.first else {
                let list = goal.milestones.map { "“\($0.title)”" }.joined(separator: ", ")
                throw ToolError(candidates.isEmpty
                    ? "No milestone on “\(goal.name)” matches “\(query)”. Its milestones: \(list.isEmpty ? "none" : list)."
                    : "“\(query)” matches several milestones: \(candidates.map { "“\($0.title)”" }.joined(separator: ", ")).")
            }
            milestone = only
        }
        guard milestone.isDone == undo else {
            return "“\(milestone.title)” is already \(undo ? "not done" : "done")."
        }
        let now = clock()
        try write { $0.toggleMilestone(milestone.id, in: goal.id, at: now) }
        return undo ? "Marked “\(milestone.title)” as not done." : "Completed “\(milestone.title)” on “\(goal.name)”."
    }

    private func addLink(_ args: Arguments) throws -> String {
        let data = try readData()
        let goal = try resolveGoal(args.required("goal"), in: data)
        let text = try args.required("url").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme.lowercased()) else {
            throw ToolError("url must be a web link starting with http:// or https://.")
        }
        let link = GoalLink(title: args.string("title") ?? url.host() ?? text, url: url)
        try write { $0.upsertLink(link, in: goal.id) }
        return "Added the link “\(link.title)” to “\(goal.name)”."
    }

    // MARK: - Reading and writing

    private func readData() throws -> AppData {
        try storage.read()
    }

    private func write(_ change: (inout AppData) -> Void) throws {
        let result = try storage.change(change)
        guard result.after != result.before else {
            throw ToolError("Nothing was saved: the change made no difference, or the data couldn't be read.")
        }
    }

    // MARK: - Finding goals

    /// A goal by its id, its exact name, or a unique part of its name; active goals first.
    func resolveGoal(_ query: String, in data: AppData) throws -> Goal {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text), let goal = data.goal(id) { return goal }
        let ordered = data.goals.filter { !$0.isArchived } + data.goals.filter(\.isArchived)
        if let exact = ordered.first(where: { $0.name.localizedCaseInsensitiveCompare(text) == .orderedSame }) { return exact }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let matches = ordered.filter { $0.name.range(of: text, options: options) != nil }
        let active = matches.filter { !$0.isArchived }
        let candidates = active.isEmpty ? matches : active
        if candidates.count == 1, let goal = candidates.first { return goal }
        if candidates.isEmpty {
            throw ToolError("No goal matches “\(text)”. Use list_goals to see them.")
        }
        throw ToolError("“\(text)” matches several goals: \(candidates.map { "“\($0.name)”" }.joined(separator: ", ")). Say which one.")
    }

    // MARK: - Text

    private func summary(of goal: Goal, engine: ProgressEngine, now: Date) -> String {
        var text = "\(goal.name): \(goal.targetDescription). \(periodLabel(goal)): \(progress(of: goal, engine: engine, now: now))"
        let streak = engine.streak(for: goal, now: now)
        if streak.current > 1 { text += ", \(streak.current)-\(streak.unit) streak" }
        if goal.isArchived { text += " (archived)" }
        return text + ". [id: \(goal.id)]"
    }

    private func progress(of goal: Goal, engine: ProgressEngine, now: Date) -> String {
        let text = goal.progressText(engine.currentAmount(for: goal, now: now), target: engine.target(for: goal))
        return engine.isComplete(goal, now: now) ? "\(text), done" : text
    }

    private func periodLabel(_ goal: Goal) -> String {
        switch goal.effectivePeriod {
        case .daily: "Today"
        case .weekly: "This week"
        case .monthly: "This month"
        case .yearly: "This year"
        case .total: "So far"
        }
    }

    private func amountText(_ amount: Double, for goal: Goal) -> String {
        if goal.kind == .time { return Formatting.duration(amount) }
        let unit = goal.displayUnit
        return unit.isEmpty ? Formatting.number(amount) : "\(Formatting.number(amount)) \(Formatting.unit(unit, for: amount))"
    }

    private func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
    }

    private func moment(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }

    // MARK: - Reading arguments

    /// A day: "2026-12-31", "today", "tomorrow" or "yesterday".
    func parseDay(_ text: String) throws -> Date {
        let now = clock()
        switch text.lowercased().trimmingCharacters(in: .whitespaces) {
        case "today": return calendar.startOfDay(for: now)
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        case "yesterday": return calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        default:
            let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
                throw ToolError("“\(text)” isn't a date; use YYYY-MM-DD.")
            }
            return date
        }
    }

    /// When progress happened: now when omitted or "today"; noon on another day; or an exact
    /// ISO 8601 time.
    func moment(_ text: String?) throws -> Date {
        let now = clock()
        guard let text, !text.isEmpty, text.lowercased() != "today", text.lowercased() != "now" else { return now }
        if text.count > 10, let exact = ISO8601DateFormatter().date(from: text) { return exact }
        let day = try parseDay(text)
        if calendar.isDate(day, inSameDayAs: now) { return now }
        guard day <= now else { throw ToolError("Progress can't be logged in the future.") }
        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }

    static func period(_ text: String) throws -> GoalPeriod {
        switch text.lowercased() {
        case "daily", "day": return .daily
        case "weekly", "week": return .weekly
        case "monthly", "month": return .monthly
        case "yearly", "year", "annually": return .yearly
        case "total", "overall", "once": return .total
        default: throw ToolError("period must be daily, weekly, monthly, yearly or total.")
        }
    }

    static func color(_ text: String) throws -> GoalColor {
        guard let color = GoalColor(rawValue: text.lowercased()) else {
            throw ToolError("color must be one of: \(GoalColor.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return color
    }

    private static let weekdayKeys = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    /// Calendar weekdays (1 is Sunday) from names: "mon", "Tuesday", or "weekdays", "weekends".
    static func weekdays(_ names: [String]) throws -> Set<Int> {
        var days = Set<Int>()
        for name in names.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) {
            switch name {
            case "weekdays": days.formUnion(2...6)
            case "weekends", "weekend": days.formUnion([1, 7])
            case "every day", "everyday", "daily", "all": days.formUnion(1...7)
            default:
                guard let index = weekdayKeys.firstIndex(of: String(name.prefix(3))) else {
                    throw ToolError("“\(name)” isn't a day of the week.")
                }
                days.insert(index + 1)
            }
        }
        guard !days.isEmpty else { throw ToolError("weekdays needs at least one day.") }
        return days
    }

    static func weekdayNames(_ days: Set<Int>) -> String {
        days.sorted().map { weekdayKeys[($0 - 1) % 7].capitalized }.joined(separator: ", ")
    }
}

/// A tool call's arguments, read leniently: what a model sends isn't always the exact type.
struct Arguments {
    let value: JSONValue
    init(_ value: JSONValue) { self.value = value }

    func string(_ key: String) -> String? {
        switch value[key] {
        case .string(let text): text
        case .number(let number): Formatting.number(number)
        default: nil
        }
    }

    func number(_ key: String) -> Double? { value[key]?.number }
    func bool(_ key: String) -> Bool? { value[key]?.bool }

    func strings(_ key: String) -> [String]? {
        switch value[key] {
        case .array(let items): items.compactMap(\.string)
        case .string(let text): text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        default: nil
        }
    }

    func required(_ key: String) throws -> String {
        guard let text = string(key), !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ToolError("\(key) is required.")
        }
        return text
    }
}
