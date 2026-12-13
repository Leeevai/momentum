import Foundation

/// A note: a title and free text, on its own or kept in a group or a project.
public struct Note: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    /// The text, written freely; Markdown reads as such where the app shows it.
    public var body: String
    /// The group it's in, if any. A note in a project is in the project's group.
    public var groupID: UUID?
    public var projectID: UUID?
    /// Pinned notes come first.
    public var isPinned: Bool
    /// Where it sits among the notes: lower first, then newest.
    public var sortOrder: Double
    public var createdAt: Date
    /// When its title or text last changed.
    public var updatedAt: Date
    public var archivedAt: Date?

    public init(id: UUID = UUID(), title: String = "", body: String = "", groupID: UUID? = nil, projectID: UUID? = nil,
                isPinned: Bool = false, sortOrder: Double = 0, createdAt: Date = .now, updatedAt: Date? = nil,
                archivedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.groupID = groupID
        self.projectID = projectID
        self.isPinned = isPinned
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.archivedAt = archivedAt
    }

    public var isArchived: Bool { archivedAt != nil }

    /// The title, or the text's first line when there's no title.
    public var displayTitle: String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let line = body.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return line.isEmpty ? "New note" : line
    }

    /// The text after the title's line, for a preview.
    public var preview: String {
        let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let rest = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? lines.dropFirst() : lines[...]
        return rest.first { !$0.isEmpty } ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, body, groupID, projectID, isPinned, sortOrder, createdAt, updatedAt, archivedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        title = try c.decode(.title, default: "")
        body = try c.decode(.body, default: "")
        groupID = try? c.decodeIfPresent(UUID.self, forKey: .groupID)
        projectID = try? c.decodeIfPresent(UUID.self, forKey: .projectID)
        isPinned = (try? c.decode(.isPinned, default: false)) ?? false
        sortOrder = (try? c.decode(.sortOrder, default: Double(0))).flatMap { $0.isFinite ? $0 : nil } ?? 0
        createdAt = try c.decode(.createdAt, default: .now)
        updatedAt = (try? c.decode(.updatedAt, default: createdAt)) ?? createdAt
        archivedAt = try? c.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

/// A column of the board, as on a GitHub project: To do, Doing, Done, or one's own.
public struct BoardColumn: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var color: GoalColor
    /// Where it sits, left to right: lower first.
    public var sortOrder: Double
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, color: GoalColor = .gray, sortOrder: Double = 0, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.color = color
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    /// The board a file without columns of its own shows. Fixed ids, so every device agrees on
    /// them without anything being written; editing the columns stores them.
    public static let defaults: [BoardColumn] = [
        BoardColumn(id: UUID(uuidString: "6D6F6D65-6E74-554D-8000-000000000001")!, name: "To do", color: .gray,
                    sortOrder: 0, createdAt: Date(timeIntervalSince1970: 0)),
        BoardColumn(id: UUID(uuidString: "6D6F6D65-6E74-554D-8000-000000000002")!, name: "Doing", color: .blue,
                    sortOrder: 1, createdAt: Date(timeIntervalSince1970: 0)),
        BoardColumn(id: UUID(uuidString: "6D6F6D65-6E74-554D-8000-000000000003")!, name: "Done", color: .green,
                    sortOrder: 2, createdAt: Date(timeIntervalSince1970: 0)),
    ]

    private enum CodingKeys: String, CodingKey { case id, name, color, sortOrder, createdAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "Column")
        // A color from a newer version falls back rather than drop the column.
        color = (try? c.decode(.color, default: .gray)) ?? .gray
        sortOrder = (try? c.decode(.sortOrder, default: Double(0))).flatMap { $0.isFinite ? $0 : nil } ?? 0
        createdAt = try c.decode(.createdAt, default: .now)
    }
}

/// Where a goal, project or note sits on the board. Kept apart from the item, so moving a card
/// on one device never conflicts with editing the goal on another.
public struct BoardCard: Codable, Identifiable, Hashable, Sendable {
    /// The goal's, project's or note's id.
    public var id: UUID
    /// Its column; nil, or a column that's gone, is "No status".
    public var columnID: UUID?
    /// Where it sits in its column: lower first.
    public var sortOrder: Double
    /// When it was last moved.
    public var movedAt: Date

    public init(id: UUID, columnID: UUID?, sortOrder: Double = 0, movedAt: Date = .now) {
        self.id = id
        self.columnID = columnID
        self.sortOrder = sortOrder
        self.movedAt = movedAt
    }

    private enum CodingKeys: String, CodingKey { case id, columnID, sortOrder, movedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        columnID = try? c.decodeIfPresent(UUID.self, forKey: .columnID)
        sortOrder = (try? c.decode(.sortOrder, default: Double(0))).flatMap { $0.isFinite ? $0 : nil } ?? 0
        movedAt = try c.decode(.movedAt, default: .distantPast)
    }
}

extension Note: OrganizationRecord {}

extension BoardColumn: OrganizationRecord {}

extension BoardCard: OrganizationRecord {
    public var createdAt: Date { movedAt }
}
