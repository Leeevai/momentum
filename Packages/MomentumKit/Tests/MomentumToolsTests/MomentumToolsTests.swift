import Foundation
import Testing
import MomentumCore
@testable import MomentumTools

/// Chicago, weeks from Monday: as the core tests, so nothing depends on the machine.
private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Chicago")!
    calendar.firstWeekday = 2
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private let now = date(2026, 12, 10, 15)

/// Tools over a data file of their own, holding `goals`.
private func makeTools(_ goals: [Goal] = []) -> (MomentumTools, FileStore) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("momentum-tools-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = FileStore(fileURL: folder.appendingPathComponent("data.json"))
    // Written outright: an update saves nothing for a change that makes no difference (no goals).
    store.replace(with: AppData(goals: goals))
    return (MomentumTools(store: store, calendar: calendar, clock: { now }), store)
}

private func goal(_ name: String, kind: GoalKind = .time, target: Double = 3600, category: String = "") -> Goal {
    Goal(name: name, category: category, kind: kind, period: .daily, target: target, createdAt: date(2026, 11, 1))
}

@Suite("MCP protocol")
struct MCPProtocolTests {
    let server = MCPServer(tools: makeTools().0)

    private func decode(_ line: String?) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(try #require(line).utf8))
    }

    @Test("initialize answers with the version asked for, the server's name and its tools capability")
    func initialize() throws {
        let answer = try decode(server.handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}"#))
        let version = answer["result"]?["protocolVersion"]?.string
        let name = answer["result"]?["serverInfo"]?["name"]?.string
        let tools = answer["result"]?["capabilities"]?["tools"]
        #expect(version == "2025-06-18")
        #expect(name == "momentum")
        #expect(tools != nil)
    }

    @Test("A version it doesn't know gets its newest")
    func unknownVersion() throws {
        let answer = try decode(server.handle(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#))
        let version = answer["result"]?["protocolVersion"]?.string
        #expect(version == MCPServer.protocolVersions[0])
    }

    @Test("Notifications get no answer; unknown methods and bad JSON get JSON-RPC errors")
    func errors() throws {
        let notification = server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(notification == nil)
        let unknown = try decode(server.handle(#"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#))
        let code = unknown["error"]?["code"]?.number
        #expect(code == -32601)
        let garbage = try decode(server.handle("not json"))
        let parseCode = garbage["error"]?["code"]?.number
        #expect(parseCode == -32700)
    }

    @Test("tools/list lists every tool with an object schema")
    func listTools() throws {
        let answer = try decode(server.handle(#"{"jsonrpc":"2.0","id":4,"method":"tools/list"}"#))
        let tools = try #require(answer["result"]?["tools"]?.array)
        let names = tools.compactMap { $0["name"]?.string }
        let schemas = tools.compactMap { $0["inputSchema"]?["type"]?.string }
        #expect(names == MomentumTools.definitions.map(\.name))
        #expect(names.contains("log_progress"))
        #expect(schemas.allSatisfy { $0 == "object" })
    }

    @Test("A tool that fails answers with isError and the reason, not a JSON-RPC error")
    func toolError() throws {
        let answer = try decode(server.handle(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"get_goal","arguments":{"goal":"nothing"}}}"#))
        let isError = answer["result"]?["isError"]?.bool
        let text = answer["result"]?["content"]?.array?.first?["text"]?.string ?? ""
        #expect(isError == true)
        #expect(text.contains("No goal matches"))
    }
}

@Suite("Momentum tools")
struct MomentumToolsTests {
    @Test("add_goal makes a time goal from minutes, in its category")
    func addTimeGoal() throws {
        let (tools, store) = makeTools()
        let text = try tools.call("add_goal", arguments: ["name": "Deep work", "kind": "time", "target": 90, "category": "Work", "color": "teal"])
        let added = try #require(store.load().goals.first)
        let target = added.target
        let category = added.category
        let color = added.color
        #expect(text.contains("Added “Deep work”"))
        #expect(target == 5400)
        #expect(category == "Work")
        #expect(color == .teal)
    }

    @Test("add_goal refuses a second active goal with the same name, and a target it needs but lacks")
    func addGoalRefusals() throws {
        let (tools, _) = makeTools([goal("Reading")])
        #expect(throws: ToolError.self) { try tools.call("add_goal", arguments: ["name": "reading", "kind": "count", "target": 1]) }
        #expect(throws: ToolError.self) { try tools.call("add_goal", arguments: ["name": "Run", "kind": "amount"]) }
        #expect(throws: ToolError.self) { try tools.call("add_goal", arguments: ["name": "Run", "kind": "jogging", "target": 5]) }
    }

    @Test("add_goal reads weekday names and milestones")
    func addGoalDetails() throws {
        let (tools, store) = makeTools()
        _ = try tools.call("add_goal", arguments: ["name": "Gym", "kind": "count", "target": 1, "weekdays": ["mon", "Wednesday", "fri"]])
        _ = try tools.call("add_goal", arguments: ["name": "Launch", "kind": "milestones", "milestones": ["Draft", "Review", "Ship"]])
        let goals = store.load().goals
        let gym = try #require(goals.first { $0.name == "Gym" })
        let launch = try #require(goals.first { $0.name == "Launch" })
        let weekdays = gym.weekdays
        let steps = launch.milestones.map(\.title)
        let launchTarget = launch.target
        #expect(weekdays == [2, 4, 6])
        #expect(steps == ["Draft", "Review", "Ship"])
        #expect(launchTarget == 0)
    }

    @Test("log_progress finds a goal by part of its name and logs minutes on a time goal")
    func logByLooseName() throws {
        let (tools, store) = makeTools([goal("Git Course By Mosh"), goal("Ledger", kind: .count, target: 3)])
        let text = try tools.call("log_progress", arguments: ["goal": "git course", "amount": 30, "note": "Branches"])
        let entry = try #require(store.load().entries.first)
        let amount = entry.amount
        let note = entry.note
        let when = entry.date
        #expect(amount == 1800)
        #expect(note == "Branches")
        #expect(when == now)
        #expect(text.contains("30m"))
    }

    @Test("log_progress on another day logs at noon there, and never in the future")
    func logOnAnotherDay() throws {
        let (tools, store) = makeTools([goal("Water", kind: .count, target: 8)])
        _ = try tools.call("log_progress", arguments: ["goal": "Water", "amount": 2, "date": "yesterday"])
        let when = try #require(store.load().entries.first).date
        #expect(when == date(2026, 12, 9, 12))
        #expect(throws: ToolError.self) { try tools.call("log_progress", arguments: ["goal": "Water", "amount": 1, "date": "2026-12-25"]) }
    }

    @Test("A name that matches several goals lists them instead of guessing")
    func ambiguousName() throws {
        let (tools, store) = makeTools([goal("Read fiction"), goal("Read papers")])
        #expect(throws: ToolError.self) { try tools.call("log_progress", arguments: ["goal": "read", "amount": 10]) }
        let entries = store.load().entries
        #expect(entries.isEmpty)
        // An exact name wins over the others that contain it.
        let exact = try tools.resolveGoal("read papers", in: store.load()).name
        #expect(exact == "Read papers")
    }

    @Test("update_goal changes only the fields given")
    func updateGoal() throws {
        var original = goal("Deep work")
        original.deadline = date(2027, 1, 1)
        let (tools, store) = makeTools([original])
        let text = try tools.call("update_goal", arguments: ["goal": "deep", "target": 120, "deadline": "", "weekdays": ["weekdays"]])
        let updated = try #require(store.load().goals.first)
        let target = updated.target
        let deadline = updated.deadline
        let weekdays = updated.weekdays
        let name = updated.name
        #expect(target == 7200)
        #expect(deadline == nil)
        #expect(weekdays == Set(2...6))
        #expect(name == "Deep work")
        #expect(text.contains("Updated “Deep work”"))
    }

    @Test("Milestones are added, then checked off by part of their title")
    func milestones() throws {
        let (tools, store) = makeTools([goal("Launch", kind: .milestones, target: 0)])
        _ = try tools.call("add_milestone", arguments: ["goal": "Launch", "title": "Write the press kit", "due": "2026-12-20"])
        _ = try tools.call("complete_milestone", arguments: ["goal": "Launch", "milestone": "press kit"])
        let milestone = try #require(store.load().goals.first?.milestones.first)
        let done = milestone.isDone
        let due = milestone.dueDate
        #expect(done)
        #expect(due == date(2026, 12, 20, 0))
        let again = try tools.call("complete_milestone", arguments: ["goal": "Launch", "milestone": "press kit"])
        #expect(again.contains("already done"))
    }

    @Test("archive_goal archives, and restores with restore")
    func archive() throws {
        let (tools, store) = makeTools([goal("Old habit")])
        _ = try tools.call("archive_goal", arguments: ["goal": "Old habit"])
        let archived = try #require(store.load().goals.first).isArchived
        #expect(archived)
        _ = try tools.call("archive_goal", arguments: ["goal": "Old habit", "restore": true])
        let restored = try #require(store.load().goals.first).isArchived
        #expect(!restored)
    }

    @Test("Changes are stamped for sync, as the app's own saves are")
    func stampsForSync() throws {
        let (tools, store) = makeTools()
        _ = try tools.call("add_goal", arguments: ["name": "Stretch", "kind": "count", "target": 1])
        let data = store.load()
        let id = try #require(data.goals.first).id
        let stamped = data.sync.stamps["goal:\(id.uuidString)"] != nil
        #expect(stamped)
    }

    @Test("list_goals and today read the goals with their progress")
    func reading() throws {
        let (tools, _) = makeTools([goal("Deep work", category: "Work"), goal("Water", kind: .count, target: 8, category: "Health")])
        _ = try tools.call("log_progress", arguments: ["goal": "Water", "amount": 8])
        let list = try tools.call("list_goals", arguments: [:])
        let today = try tools.call("today", arguments: [:])
        #expect(list.contains("Work:"))
        #expect(list.contains("Health:"))
        #expect(today.contains("1 of 2 done"))
    }

    @Test("Without a data file nothing is created, and the path is named")
    func missingFile() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("momentum-missing-\(UUID().uuidString)/data.json")
        let tools = MomentumTools(store: FileStore(fileURL: missing), calendar: calendar, clock: { now })
        #expect(throws: ToolError.self) { try tools.call("add_goal", arguments: ["name": "Gym", "kind": "count", "target": 1]) }
        let created = FileManager.default.fileExists(atPath: missing.path)
        #expect(!created)
    }

    @Test("Unknown tools are refused")
    func unknownTool() {
        let (tools, _) = makeTools()
        #expect(throws: ToolError.self) { try tools.call("delete_everything", arguments: [:]) }
    }
}

@Suite("Momentum tools through the sync folder")
struct SyncFolderToolsTests {
    /// A sync folder holding one other device's copy, with `goals`.
    private func makeFolder(_ goals: [Goal]) throws -> (folder: URL, tools: MomentumTools) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("momentum-sync-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Momentum", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !goals.isEmpty {
            try SyncFolder(url: folder, deviceID: "MAC").write(
                SyncEnvelope(deviceID: "MAC", deviceName: "Mac", platform: "macOS", savedAt: now, data: AppData(goals: goals)))
        }
        let storage = SyncFolderStorage(folderURL: folder, deviceID: "CLAUDE", lockURL: root.appendingPathComponent("lock"), clock: { now })
        return (folder, MomentumTools(storage: storage, calendar: calendar, clock: { now }))
    }

    private func ownCopy(in folder: URL) throws -> SyncEnvelope {
        try SyncFolder.decode(Data(contentsOf: folder.appendingPathComponent("CLAUDE.momentum-sync")))
    }

    @Test("A change saves this tool's own copy: every device's goals, the change, stamped for sync")
    func savesOwnCopy() throws {
        let (folder, tools) = try makeFolder([goal("Deep work", category: "Work")])
        _ = try tools.call("add_goal", arguments: ["name": "Stretch", "kind": "count", "target": 1])
        let envelope = try ownCopy(in: folder)
        let names = envelope.data.goals.map(\.name).sorted()
        let platform = envelope.platform
        let stretch = try #require(envelope.data.goals.first { $0.name == "Stretch" })
        let stamped = envelope.data.sync.stamps["goal:\(stretch.id.uuidString)"] != nil
        #expect(names == ["Deep work", "Stretch"])
        #expect(platform == SyncFolderStorage.platform)
        #expect(stamped)
    }

    @Test("Reading merges the other devices' copies with its own")
    func mergesDevices() throws {
        let (folder, tools) = try makeFolder([goal("Deep work")])
        _ = try tools.call("log_progress", arguments: ["goal": "Deep work", "amount": 20])
        // Another device adds a goal after that.
        var mac = try SyncFolder.decode(Data(contentsOf: folder.appendingPathComponent("MAC.momentum-sync")))
        mac.data.goals.append(goal("Water", kind: .count, target: 8))
        try SyncFolder(url: folder, deviceID: "MAC").write(mac)
        let list = try tools.call("list_goals", arguments: [:])
        _ = try tools.call("log_progress", arguments: ["goal": "Water", "amount": 3])
        let entries = try ownCopy(in: folder).data.entries.count
        #expect(list.contains("Water"))
        #expect(list.contains("20m"))
        #expect(entries == 2)
    }

    @Test("An empty sync folder is refused rather than starting from nothing")
    func emptyFolder() throws {
        let (folder, tools) = try makeFolder([])
        #expect(throws: ToolError.self) { try tools.call("add_goal", arguments: ["name": "Gym", "kind": "count", "target": 1]) }
        let written = FileManager.default.fileExists(atPath: folder.appendingPathComponent("CLAUDE.momentum-sync").path)
        #expect(!written)
    }
}
