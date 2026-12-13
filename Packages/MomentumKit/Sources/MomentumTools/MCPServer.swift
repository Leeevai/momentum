import Foundation
import MomentumCore

/// The Model Context Protocol over JSON-RPC 2.0: answers one message at a time. The executable
/// reads messages from stdin, one per line, and writes the answers to stdout.
public final class MCPServer: Sendable {
    public static let name = "momentum"
    public static let version = "1.0.0"
    /// Newest first; a client asking for another gets the newest.
    static let protocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    static let instructions = """
        Momentum is the owner's goal tracker (Mac, iPhone, Apple Watch). These tools read and change \
        their real data, which syncs to every device. Call list_goals or today first to see the goals \
        and their names; goals can then be named loosely. Time is given in minutes. Confirm before \
        archiving a goal.
        """

    let tools: MomentumTools

    public init(tools: MomentumTools) {
        self.tools = tools
    }

    /// The answer to one JSON-RPC message, or nil for a notification.
    public func handle(_ line: String) -> String? {
        guard let bytes = line.data(using: .utf8), let message = try? JSONDecoder().decode(JSONValue.self, from: bytes),
              case .object = message else {
            return Self.encode(["jsonrpc": "2.0", "id": .null, "error": ["code": -32700, "message": "Parse error"]])
        }
        guard let id = message["id"], id != .null else { return nil }   // a notification: no answer
        let method = message["method"]?.string ?? ""
        let params = message["params"] ?? .object([:])
        switch method {
        case "initialize":
            return Self.result(id, initialize(params))
        case "ping":
            return Self.result(id, .object([:]))
        case "tools/list":
            return Self.result(id, ["tools": .array(MomentumTools.definitions.map(Self.describe))])
        case "tools/call":
            return Self.result(id, call(params))
        default:
            return Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": .string("Method not found: \(method)")]])
        }
    }

    private func initialize(_ params: JSONValue) -> JSONValue {
        let asked = params["protocolVersion"]?.string ?? ""
        let version = Self.protocolVersions.contains(asked) ? asked : Self.protocolVersions[0]
        return [
            "protocolVersion": .string(version),
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": .string(Self.name), "version": .string(Self.version)],
            "instructions": .string(Self.instructions),
        ]
    }

    /// A tool's answer. A tool that fails answers with `isError`, so the model reads why and can
    /// try again; only an unknown protocol method is a JSON-RPC error.
    private func call(_ params: JSONValue) -> JSONValue {
        let name = params["name"]?.string ?? ""
        do {
            let text = try tools.call(name, arguments: params["arguments"] ?? .object([:]))
            return ["content": [["type": "text", "text": .string(text)]], "isError": false]
        } catch {
            let message = (error as? ToolError)?.description ?? error.localizedDescription
            return ["content": [["type": "text", "text": .string(message)]], "isError": true]
        }
    }

    private static func describe(_ tool: ToolDefinition) -> JSONValue {
        [
            "name": .string(tool.name),
            "description": .string(tool.description),
            "inputSchema": tool.inputSchema,
            "annotations": ["readOnlyHint": .bool(tool.readOnly), "destructiveHint": false, "openWorldHint": false],
        ]
    }

    private static func result(_ id: JSONValue, _ result: JSONValue) -> String {
        encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func encode(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? encoder.encode(value), let text = String(data: bytes, encoding: .utf8) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#
        }
        return text
    }
}

// MARK: - The tools' definitions

extension MomentumTools {
    private static func object(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .array(required.map { .string($0) }), "additionalProperties": false]
    }
    private static func text(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }
    private static func number(_ description: String) -> JSONValue { ["type": "number", "description": .string(description)] }
    private static func flag(_ description: String) -> JSONValue { ["type": "boolean", "description": .string(description)] }
    private static func choice(_ values: [String], _ description: String) -> JSONValue {
        ["type": "string", "enum": .array(values.map { .string($0) }), "description": .string(description)]
    }
    private static func list(_ description: String) -> JSONValue {
        ["type": "array", "items": ["type": "string"], "description": .string(description)]
    }

    private static let goal = text("The goal: its name (any unique part of it works) or its id.")
    private static let periods = ["daily", "weekly", "monthly", "yearly", "total"]

    public static let definitions: [ToolDefinition] = goalDefinitions + organizationDefinitions + workspaceDefinitions

    static let goalDefinitions: [ToolDefinition] = [
        ToolDefinition(
            name: "list_goals",
            description: "List the goals by group, each with its target, this period's progress, its streak, its project and id.",
            inputSchema: object([
                "include_archived": flag("Include archived goals too. Default false."),
                "group": text("Only goals in this group (a category is a group)."),
            ]),
            readOnly: true
        ),
        ToolDefinition(
            name: "get_goal",
            description: "One goal in full: target, schedule, progress, streak, what it follows (a book, course, series or video), milestones with ids, links and the latest entries.",
            inputSchema: object(["goal": goal], required: ["goal"]),
            readOnly: true
        ),
        ToolDefinition(
            name: "today",
            description: "What's due today, how far each goal is, and any running focus session.",
            inputSchema: object([:]),
            readOnly: true
        ),
        ToolDefinition(
            name: "list_entries",
            description: "Logged progress, newest first.",
            inputSchema: object([
                "goal": text("Only this goal's entries (name or id). Default: every goal."),
                "days": number("How many days back, today included. Default 7."),
            ]),
            readOnly: true
        ),
        ToolDefinition(
            name: "add_goal",
            description: "Add a goal. Kinds: time (focused minutes), count (times done, e.g. workouts), amount (any number with a unit, e.g. pages or km), milestones (a checklist of steps) or books (a reading list).",
            inputSchema: object([
                "name": text("The goal's name, e.g. “Deep work”."),
                "kind": choice(GoalKind.allCases.map(\.rawValue), "What it measures."),
                "target": number("How much per period: minutes for time, books for books, a number in the unit otherwise. Not used for milestones."),
                "period": choice(periods, "How often the target resets. Default daily (books: yearly, milestones: total)."),
                "unit": text("For count and amount goals: what is counted, e.g. “pages”, “km”, “workouts”."),
                "category": text("A category to group it under, e.g. Learning, Health, Work. Prefer group."),
                "group": text("The group to put it in: its name or id (see list_groups)."),
                "project": text("The project to put it in: its name or id (see list_projects). It joins the project's group."),
                "details": text("Notes about the goal."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "Its color. Default: one not used much yet."),
                "symbol": text("An SF Symbol name for its icon, e.g. “book.fill”. Default: one for its kind."),
                "weekdays": list("For daily goals, the days it's due: “mon”…“sun”, or “weekdays”, “weekends”. Default every day."),
                "deadline": text("A date to reach it by, YYYY-MM-DD."),
                "milestones": list("For milestones goals: the steps, in order."),
            ], required: ["name", "kind"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "update_goal",
            description: "Change a goal: any field given is set, the rest stay. Its kind can't change.",
            inputSchema: object([
                "goal": goal,
                "name": text("A new name."),
                "target": number("A new target: minutes for time goals."),
                "period": choice(periods, "A new period."),
                "unit": text("A new unit."),
                "category": text("A new category; empty to clear it."),
                "details": text("New notes."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "A new color."),
                "symbol": text("A new SF Symbol name."),
                "weekdays": list("The days a daily goal is due."),
                "deadline": text("A new deadline, YYYY-MM-DD; empty to clear it."),
            ], required: ["goal"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "archive_goal",
            description: "Archive a goal (it leaves Today and the widgets, its history stays), or restore an archived one.",
            inputSchema: object([
                "goal": goal,
                "restore": flag("Restore it instead of archiving it."),
            ], required: ["goal"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "log_progress",
            description: "Log progress on a goal: minutes for time goals, pages for books goals, the goal's unit otherwise. On a goal following a book, course, series or video, its position moves too. Negative amounts correct a mistake.",
            inputSchema: object([
                "goal": goal,
                "amount": number("How much: minutes for time goals, pages for books, the goal's unit otherwise."),
                "date": text("When: YYYY-MM-DD, “yesterday”, or an ISO 8601 time. Default now."),
                "note": text("A note on the entry."),
                "duration_minutes": number("For count and amount goals: how long it took, e.g. a 45-minute run."),
            ], required: ["goal", "amount"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "add_milestone",
            description: "Add a milestone (a step) to a goal.",
            inputSchema: object([
                "goal": goal,
                "title": text("The milestone."),
                "due": text("When it's due, YYYY-MM-DD."),
            ], required: ["goal", "title"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "complete_milestone",
            description: "Check off a goal's milestone, or uncheck it with undo.",
            inputSchema: object([
                "goal": goal,
                "milestone": text("The milestone: its title (any unique part) or id."),
                "undo": flag("Mark it not done instead."),
            ], required: ["goal", "milestone"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "add_link",
            description: "Attach a web link to a goal: a course page, a document, a playlist.",
            inputSchema: object([
                "goal": goal,
                "url": text("The link, http:// or https://."),
                "title": text("What to call it. Default: the site's name."),
            ], required: ["goal", "url"]),
            readOnly: false
        ),
    ]

    private static let groupRef = text("The group: its name (any unique part works) or its id.")
    private static let projectRef = text("The project: its name (any unique part works) or its id.")
    private static let statuses = ProjectStatus.allCases.map(\.rawValue)

    static let organizationDefinitions: [ToolDefinition] = [
        ToolDefinition(
            name: "list_groups",
            description: "The groups (areas like Work, Health; each category is one), each with its projects and the goals in no project, and what's in no group.",
            inputSchema: object([:]),
            readOnly: true
        ),
        ToolDefinition(
            name: "add_group",
            description: "Add a group: an area goals and projects sit under.",
            inputSchema: object([
                "name": text("Its name, e.g. Work."),
                "symbol": text("An SF Symbol name for its icon, e.g. “briefcase”."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "Its color. Default gray."),
                "details": text("What it's for."),
            ], required: ["name"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "update_group",
            description: "Change a group: renaming it renames the category of every goal in it. Fields not given stay.",
            inputSchema: object([
                "group": groupRef,
                "name": text("A new name."),
                "symbol": text("A new SF Symbol name."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "A new color."),
                "details": text("New details."),
                "archived": flag("Archive it (true) or restore it (false)."),
            ], required: ["group"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "list_projects",
            description: "The projects, each with its status, progress (its goals together), goals done, due date and id.",
            inputSchema: object([
                "group": text("Only projects in this group."),
                "include_done": flag("Include done projects. Default true."),
                "include_archived": flag("Include archived projects. Default false."),
            ]),
            readOnly: true
        ),
        ToolDefinition(
            name: "get_project",
            description: "One project in full: status, group, outcome, dates with days left, progress, its goals with their progress, notes and links.",
            inputSchema: object(["project": projectRef], required: ["project"]),
            readOnly: true
        ),
        ToolDefinition(
            name: "add_project",
            description: "Add a project: a finish line made of goals, e.g. “Launch the app” or “Learn Rust”.",
            inputSchema: object([
                "name": text("Its name."),
                "details": text("The outcome: what finishing it looks like."),
                "notes": text("Notes: decisions, what's next, what's in the way."),
                "group": text("The group to put it in (name or id)."),
                "status": choice(statuses, "Where it stands. Default active."),
                "start": text("When it starts, YYYY-MM-DD."),
                "due": text("When it's due, YYYY-MM-DD."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "Its color."),
                "symbol": text("An SF Symbol name for its icon, e.g. “shippingbox”."),
                "goals": list("Existing goals to put in it (names or ids)."),
            ], required: ["name"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "update_project",
            description: "Change a project: status, details, notes, dates, group, links. Fields not given stay; an empty string clears a date or the group.",
            inputSchema: object([
                "project": projectRef,
                "name": text("A new name."),
                "details": text("A new outcome."),
                "notes": text("New notes, replacing the old."),
                "append_notes": text("A line to add to the notes."),
                "group": text("A group to move it to (its goals move too); empty for none."),
                "status": choice(statuses, "A new status; done records when."),
                "start": text("A start date, YYYY-MM-DD; empty to clear."),
                "due": text("A due date, YYYY-MM-DD; empty to clear."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "A new color."),
                "symbol": text("A new SF Symbol name."),
                "add_link": text("A link to add, http:// or https://."),
                "archived": flag("Archive it (true) or restore it (false)."),
            ], required: ["project"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "move_goal",
            description: "Put a goal in a project (it joins the project's group) or straight in a group. Give project or group; an empty string takes it out.",
            inputSchema: object([
                "goal": goal,
                "project": text("The project to put it in; empty to take it out of its project."),
                "group": text("The group to put it in, out of any project; empty for no group."),
            ], required: ["goal"]),
            readOnly: false
        ),
    ]

    private static let noteRef = text("The note: its title (any unique part works) or its id.")
    private static let columnRef = text("The board column: its name (any unique part works) or its id.")

    static let workspaceDefinitions: [ToolDefinition] = [
        ToolDefinition(
            name: "list_notes",
            description: "The notes, pinned first then newest, with where each lives (group › project) and its first line. Narrow by group, project or a search of title and text.",
            inputSchema: object([
                "group": groupRef,
                "project": projectRef,
                "search": text("Words to find in a note's title or text."),
                "include_archived": flag("Include archived notes. Default false."),
            ]),
            readOnly: true
        ),
        ToolDefinition(
            name: "get_note",
            description: "A note's full text, where it lives and its column on the board.",
            inputSchema: object(["note": noteRef], required: ["note"]),
            readOnly: true
        ),
        ToolDefinition(
            name: "add_note",
            description: "Write a note: a title and text (Markdown reads well), on its own or in a group or project, optionally pinned or put in a board column.",
            inputSchema: object([
                "title": text("Its title. Optional when there's text: the first line stands in."),
                "body": text("Its text."),
                "group": text("The group to keep it in: its name or id (see list_groups)."),
                "project": text("The project to keep it in (it joins the project's group): its name or id."),
                "pinned": flag("Pin it to the top of the notes."),
                "column": text("A board column to put it in, e.g. To do."),
            ]),
            readOnly: false
        ),
        ToolDefinition(
            name: "update_note",
            description: "Change a note: its title, replace or add to its text, move it to a group or project (empty string for none), pin, or archive it.",
            inputSchema: object([
                "note": noteRef,
                "title": text("A new title."),
                "body": text("New text, replacing what's there."),
                "append": text("Text to add at the end, on a new line."),
                "group": text("The group to move it to, out of any project; empty for no group."),
                "project": text("The project to move it to; empty to take it out of its project."),
                "pinned": flag("Pin (true) or unpin (false)."),
                "archived": flag("Archive (true) or restore (false)."),
            ], required: ["note"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "delete_note",
            description: "Delete a note for good (the app can undo it there, Claude can't). Prefer update_note with archived: true unless asked to delete.",
            inputSchema: object(["note": noteRef], required: ["note"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "show_board",
            description: "The board as columns, left to right, with the goals, projects and notes in each, in order, and those with no status.",
            inputSchema: object([
                "kinds": list("Which kinds to show: goals, projects, notes. Default all."),
                "group": groupRef,
            ]),
            readOnly: true
        ),
        ToolDefinition(
            name: "move_card",
            description: "Move a goal, project or note to a board column (or “No status”), last in it or before another card.",
            inputSchema: object([
                "item": text("The goal, project or note: its name or id."),
                "kind": choice(["goal", "project", "note"], "What the item is, when a name could be more than one."),
                "column": text("The column, e.g. Doing, or “No status”."),
                "before": text("A card in that column to put it before; last when left out."),
            ], required: ["item", "column"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "add_column",
            description: "Add a column at the right end of the board, e.g. Review or Waiting.",
            inputSchema: object([
                "name": text("Its name."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "Its color. Default: one not used yet."),
            ], required: ["name"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "update_column",
            description: "Rename, recolor or move a board column.",
            inputSchema: object([
                "column": columnRef,
                "name": text("A new name."),
                "color": choice(GoalColor.allCases.map(\.rawValue), "A new color."),
                "position": number("Where it goes, counting from 1 at the left."),
            ], required: ["column"]),
            readOnly: false
        ),
        ToolDefinition(
            name: "delete_column",
            description: "Delete a board column; its cards go to No status. The board keeps at least one column.",
            inputSchema: object(["column": columnRef], required: ["column"]),
            readOnly: false
        ),
    ]

}
