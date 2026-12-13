import CryptoKit
import Foundation

/// A part of life that goals and projects are organized under: Work, Health, Learning.
///
/// A goal's free-text `category` already made a group; one with a category and no group of its
/// own belongs to that category's group, whose id comes from the name (`categoryGroupID`), so
/// every device agrees on it without anything being written. Editing such a group stores it under
/// that id.
public struct GoalGroup: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// An SF Symbol.
    public var symbol: String
    public var color: GoalColor
    /// What the group is for.
    public var details: String
    /// Where it sits among the groups: lower first, then by name.
    public var sortOrder: Double
    public var createdAt: Date
    public var archivedAt: Date?

    public static let defaultSymbol = "folder"

    /// An icon for a group named after a category, from the start of a word in its name: a
    /// briefcase for Work, books for Reading. The folder when nothing fits.
    public static func suggestedSymbol(for name: String) -> String {
        let words = name.lowercased().split { !$0.isLetter }
        for hint in symbolHints where words.contains(where: { word in hint.starts.contains { word.hasPrefix($0) } }) {
            return hint.symbol
        }
        return defaultSymbol
    }

    /// Starts of words and the icon each suggests, checked in order: Workout before Work.
    private static let symbolHints: [(starts: [String], symbol: String)] = [
        (["fit", "exercis", "workout", "gym", "run", "sport", "train", "yoga", "swim", "cycl", "hik"], "figure.run"),
        (["work", "job", "office", "career", "business", "client"], "briefcase"),
        (["read", "book", "novel", "librar"], "books.vertical"),
        (["health", "sleep", "diet", "nutrition", "food", "water"], "heart"),
        (["learn", "study", "studies", "school", "course", "class", "languag", "lesson"], "graduationcap"),
        (["music", "guitar", "piano", "song", "singing"], "music.note"),
        (["creat", "art", "design", "draw", "paint", "writ", "craft", "photo"], "paintbrush"),
        (["mind", "medit", "calm", "spirit", "pray", "gratitud"], "leaf"),
        (["money", "financ", "budget", "saving", "invest"], "dollarsign.circle"),
        (["home", "house", "chore", "clean", "garden"], "house"),
        (["family", "friend", "social", "people", "relationship"], "person.2"),
        (["code", "coding", "develop", "program", "software", "tech", "rust", "swift"], "chevron.left.forwardslash.chevron.right"),
        (["travel", "trip"], "airplane"),
        (["project"], "shippingbox"),
    ]

    public init(id: UUID = UUID(), name: String, symbol: String = Self.defaultSymbol, color: GoalColor = .gray, details: String = "",
                sortOrder: Double = 0, createdAt: Date = .now, archivedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.color = color
        self.details = details
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.archivedAt = archivedAt
    }

    public var isArchived: Bool { archivedAt != nil }

    private enum CodingKeys: String, CodingKey { case id, name, symbol, color, details, sortOrder, createdAt, archivedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "Untitled")
        symbol = try c.decode(.symbol, default: Self.defaultSymbol)
        // Cosmetic values from a newer version fall back rather than drop the group.
        color = (try? c.decode(.color, default: .gray)) ?? .gray
        details = try c.decode(.details, default: "")
        sortOrder = (try? c.decode(.sortOrder, default: Double(0))).flatMap { $0.isFinite ? $0 : nil } ?? 0
        createdAt = try c.decode(.createdAt, default: .now)
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
    }

    /// The id of the group a category makes: the same on every device, for any capitalization.
    public static func categoryGroupID(_ category: String) -> UUID {
        // A name-based (version 5) UUID in a namespace of Momentum's own.
        let namespace: [UInt8] = [0x6d, 0x6f, 0x6d, 0x65, 0x6e, 0x74, 0x75, 0x6d, 0x2d, 0x67, 0x72, 0x6f, 0x75, 0x70, 0x73, 0x21]
        let name = Array(category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8)
        var bytes = Array(Insecure.SHA1.hash(data: namespace + name).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// Where a project stands.
public enum ProjectStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Being shaped; not started.
    case planning
    case active
    /// On hold.
    case paused
    case done

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .planning: "Planning"
        case .active: "Active"
        case .paused: "Paused"
        case .done: "Done"
        }
    }

    public var symbolName: String {
        switch self {
        case .planning: "pencil.and.list.clipboard"
        case .active: "play.circle"
        case .paused: "pause.circle"
        case .done: "checkmark.circle"
        }
    }
}

/// Something with a finish line, made of goals: "Launch the app", "Learn Rust". Its progress is
/// its goals' together.
public struct Project: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// What it is and why: the outcome it's for.
    public var details: String
    /// Running notes: decisions, what's next, what's blocking.
    public var notes: String
    /// The group it's in, if any; its goals are in that group too.
    public var groupID: UUID?
    /// An SF Symbol.
    public var symbol: String
    public var color: GoalColor
    public var status: ProjectStatus
    public var startDate: Date?
    public var dueDate: Date?
    public var links: [GoalLink]
    /// Where it sits among the projects of its group: lower first, then by name.
    public var sortOrder: Double
    public var createdAt: Date
    /// When it was marked done.
    public var completedAt: Date?
    public var archivedAt: Date?

    public static let defaultSymbol = "shippingbox"

    public init(id: UUID = UUID(), name: String, details: String = "", notes: String = "", groupID: UUID? = nil,
                symbol: String = Self.defaultSymbol, color: GoalColor = .blue, status: ProjectStatus = .active,
                startDate: Date? = nil, dueDate: Date? = nil, links: [GoalLink] = [], sortOrder: Double = 0,
                createdAt: Date = .now, completedAt: Date? = nil, archivedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.details = details
        self.notes = notes
        self.groupID = groupID
        self.symbol = symbol
        self.color = color
        self.status = status
        self.startDate = startDate
        self.dueDate = dueDate
        self.links = links
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.archivedAt = archivedAt
    }

    public var isArchived: Bool { archivedAt != nil }

    private enum CodingKeys: String, CodingKey {
        case id, name, details, notes, groupID, symbol, color, status, startDate, dueDate, links, sortOrder, createdAt, completedAt, archivedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        name = try c.decode(.name, default: "Untitled")
        details = try c.decode(.details, default: "")
        notes = try c.decode(.notes, default: "")
        groupID = (try? c.decodeIfPresent(UUID.self, forKey: .groupID)) ?? nil
        symbol = try c.decode(.symbol, default: Self.defaultSymbol)
        color = (try? c.decode(.color, default: .blue)) ?? .blue
        // A status from a newer version reads as active rather than drop the project.
        status = (try? c.decode(.status, default: .active)) ?? .active
        startDate = try c.decodeIfPresent(Date.self, forKey: .startDate)
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        links = (try? c.decodeLossy(.links)) ?? []
        sortOrder = (try? c.decode(.sortOrder, default: Double(0))).flatMap { $0.isFinite ? $0 : nil } ?? 0
        createdAt = try c.decode(.createdAt, default: .now)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

/// What groups and projects share: they're ordered by `sortOrder`, then when they were made.
public protocol OrganizationRecord {
    var sortOrder: Double { get }
    var createdAt: Date { get }
}

extension GoalGroup: OrganizationRecord {}
extension Project: OrganizationRecord {}
