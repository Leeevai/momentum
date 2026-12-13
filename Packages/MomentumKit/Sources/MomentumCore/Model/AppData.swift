import Foundation

/// One unit of logged progress.
public struct LogEntry: Codable, Identifiable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable {
        case timer
        case manual
    }

    public var id: UUID
    public var goalID: UUID
    /// When the work happened (the start, for a timer session).
    public var date: Date
    /// Base units: seconds for time goals, pages for books, otherwise the goal's unit.
    /// Negative amounts are corrections.
    public var amount: Double
    public var source: Source
    public var note: String
    /// The book the pages were read in, for books goals; on a goal that follows something else
    /// (`Goal.follows`), the course, series or video the progress was made in.
    public var bookID: UUID?
    /// How the session went, if it was rated.
    public var quality: FocusQuality?
    /// How long it took, in seconds, for progress that isn't time itself: a workout, a 5 km run.
    public var duration: TimeInterval?

    public init(id: UUID = UUID(), goalID: UUID, date: Date, amount: Double, source: Source = .manual, note: String = "", bookID: UUID? = nil,
                quality: FocusQuality? = nil, duration: TimeInterval? = nil) {
        self.id = id
        self.goalID = goalID
        self.date = date
        self.amount = amount
        self.source = source
        self.note = note
        self.bookID = bookID
        self.quality = quality
        self.duration = Self.validDuration(duration)
    }

    /// A duration that's a positive number of seconds, or nil.
    public static func validDuration(_ seconds: TimeInterval?) -> TimeInterval? {
        seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    private enum CodingKeys: String, CodingKey { case id, goalID, date, amount, source, note, bookID, quality, duration }

    /// Leaves out values that are the decoding default (a manual entry, no note, no book, no
    /// duration): most entries are just an amount at a time, and the file is rewritten on every change.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(goalID, forKey: .goalID)
        try c.encode(date, forKey: .date)
        try c.encode(amount, forKey: .amount)
        if source != .manual { try c.encode(source, forKey: .source) }
        if !note.isEmpty { try c.encode(note, forKey: .note) }
        try c.encodeIfPresent(bookID, forKey: .bookID)
        try c.encodeIfPresent(quality, forKey: .quality)
        // Checked again here: a value set straight on the property that isn't a number would
        // otherwise fail the whole save.
        try c.encodeIfPresent(Self.validDuration(duration), forKey: .duration)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        goalID = try c.decode(UUID.self, forKey: .goalID)
        date = try c.decode(Date.self, forKey: .date)
        amount = try c.decode(.amount, default: 0)
        source = try c.decode(.source, default: .manual)
        note = try c.decode(.note, default: "")
        bookID = try c.decodeIfPresent(UUID.self, forKey: .bookID)
        // A rating this version doesn't know is dropped, not the entry.
        quality = (try? c.decodeIfPresent(FocusQuality.self, forKey: .quality)) ?? nil
        // A duration that isn't a positive number of seconds is dropped rather than failing the file.
        duration = Self.validDuration((try? c.decodeIfPresent(TimeInterval.self, forKey: .duration)) ?? nil)
    }
}

/// The focus timer. At most one runs at a time; pausing closes the current segment.
public struct FocusSession: Codable, Hashable, Sendable {
    public var goalID: UUID
    /// The planned length (a Pomodoro), or nil for an open-ended session.
    public var plannedDuration: TimeInterval?
    /// Finished stretches of focus, before the latest pause.
    public var segments: [DateInterval]
    /// Start of the stretch in progress; nil while paused.
    public var runningSince: Date?
    public var note: String
    /// Which block of a Pomodoro cycle this is, counting from 1.
    public var block: Int
    /// The identifier of the time zone it started in ("Asia/Tokyo"). Stopping splits it into the
    /// days of that zone, so every device that stops it logs the same pieces. Nil for sessions
    /// started before it was kept, which split in the stopping device's zone.
    public var timeZone: String?

    public init(goalID: UUID, plannedDuration: TimeInterval? = nil, start: Date, block: Int = 1, timeZone: String? = nil) {
        self.goalID = goalID
        self.plannedDuration = plannedDuration
        self.segments = []
        self.runningSince = start
        self.note = ""
        self.block = block
        self.timeZone = timeZone
    }

    public var isRunning: Bool { runningSince != nil }

    /// Whether `other` is this session, paused or resumed since: the same goal, started at the same moment.
    public func isSameSession(as other: FocusSession) -> Bool {
        goalID == other.goalID && startedAt == other.startedAt
    }

    public var startedAt: Date {
        segments.first?.start ?? runningSince ?? .distantPast
    }

    /// Focus time in finished segments.
    public var completedDuration: TimeInterval {
        segments.reduce(0) { $0 + $1.duration }
    }

    /// Every segment, the one in progress closed at `now`.
    public func allSegments(at now: Date) -> [DateInterval] {
        guard let runningSince else { return segments }
        return segments + [DateInterval(start: runningSince, end: max(runningSince, now))]
    }

    public func elapsed(at now: Date) -> TimeInterval {
        allSegments(at: now).reduce(0) { $0 + $1.duration }
    }

    public func remaining(at now: Date) -> TimeInterval? {
        plannedDuration.map { $0 - elapsed(at: now) }
    }

    /// The date an elapsed-time counter would have started from, had it never paused.
    /// Lets widgets show a live counter with `Text(_:style: .timer)`.
    public var counterReferenceDate: Date? {
        runningSince.map { $0.addingTimeInterval(-completedDuration) }
    }

    /// When the planned length is reached, if the session is running and has one.
    public var plannedEnd: Date? {
        guard let reference = counterReferenceDate, let plannedDuration else { return nil }
        return reference.addingTimeInterval(plannedDuration)
    }

    private enum CodingKeys: String, CodingKey { case goalID, plannedDuration, segments, runningSince, note, block, timeZone }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        goalID = try c.decode(UUID.self, forKey: .goalID)
        plannedDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .plannedDuration)
        segments = try c.decode(.segments, default: [])
        runningSince = try c.decodeIfPresent(Date.self, forKey: .runningSince)
        note = try c.decode(.note, default: "")
        block = max(1, try c.decode(.block, default: 1))
        // Anything but a string is dropped, not the session.
        timeZone = (try? c.decodeIfPresent(String.self, forKey: .timeZone)) ?? nil
    }
}

/// The Pomodoro rhythm: planned focus blocks chained with short breaks, and a long one after
/// every few blocks.
public struct PomodoroSettings: Codable, Hashable, Sendable {
    /// When on, a planned session that reaches its length is saved and a break begins.
    public var isEnabled: Bool
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int
    /// Blocks before a long break.
    public var blocksPerCycle: Int
    /// Starts the next block by itself when a break ends.
    public var autoStartsNextBlock: Bool

    public init(isEnabled: Bool = false, shortBreakMinutes: Int = 5, longBreakMinutes: Int = 15, blocksPerCycle: Int = 4,
                autoStartsNextBlock: Bool = false) {
        self.isEnabled = isEnabled
        self.shortBreakMinutes = shortBreakMinutes
        self.longBreakMinutes = longBreakMinutes
        self.blocksPerCycle = blocksPerCycle
        self.autoStartsNextBlock = autoStartsNextBlock
    }

    private enum CodingKeys: String, CodingKey { case isEnabled, shortBreakMinutes, longBreakMinutes, blocksPerCycle, autoStartsNextBlock }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decode(.isEnabled, default: false)
        shortBreakMinutes = max(1, try c.decode(.shortBreakMinutes, default: 5))
        longBreakMinutes = max(1, try c.decode(.longBreakMinutes, default: 15))
        blocksPerCycle = max(1, try c.decode(.blocksPerCycle, default: 4))
        autoStartsNextBlock = try c.decode(.autoStartsNextBlock, default: false)
    }
}

/// A break between Pomodoro blocks.
public struct RestPeriod: Codable, Hashable, Sendable {
    /// The goal of the block just finished, which the next block continues.
    public var goalID: UUID
    public var start: Date
    public var duration: TimeInterval
    /// Blocks finished so far in this cycle, including the one before this break.
    public var completedBlocks: Int
    /// The length of the next block.
    public var blockDuration: TimeInterval
    public var isLong: Bool

    public init(goalID: UUID, start: Date, duration: TimeInterval, completedBlocks: Int, blockDuration: TimeInterval, isLong: Bool) {
        self.goalID = goalID
        self.start = start
        self.duration = duration
        self.completedBlocks = completedBlocks
        self.blockDuration = blockDuration
        self.isLong = isLong
    }

    public var end: Date { start.addingTimeInterval(duration) }

    public func remaining(at now: Date) -> TimeInterval { max(0, end.timeIntervalSince(now)) }

    public func isOver(at now: Date) -> Bool { now >= end }

    /// The block number the next session will be.
    public var nextBlock: Int { isLong ? 1 : completedBlocks + 1 }
}

/// Background noise played during a focus session.
public enum FocusSound: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case white
    case pink
    case brown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "Off"
        case .white: "White noise"
        case .pink: "Pink noise"
        case .brown: "Brown noise (rain)"
        }
    }

    public var symbolName: String {
        switch self {
        case .off: "speaker.slash"
        case .white: "waveform"
        case .pink: "waveform.path"
        case .brown: "cloud.rain"
        }
    }
}

public struct Preferences: Codable, Hashable, Sendable {
    /// Offered first when starting a focus session on a goal with no default length.
    public var defaultFocusMinutes: Int
    public var celebratesCompletion: Bool
    public var playsSounds: Bool
    public var remindersEnabled: Bool
    public var showsTimerInMenuBar: Bool
    /// An evening nudge when a streak would break at midnight.
    public var streakNudgesEnabled: Bool
    /// Minutes after midnight for the streak nudge (20:00 by default).
    public var streakNudgeMinute: Int
    /// A summary notification on the last evening of each week.
    public var weeklyRecapEnabled: Bool
    public var focusSound: FocusSound
    /// From 0 to 1.
    public var focusSoundVolume: Double
    public var pomodoro: PomodoroSettings
    /// A morning prompt to plan the day, and an evening one to reflect on it.
    public var journalPromptsEnabled: Bool
    /// Minutes after midnight for a notification to plan the day; nil sends none.
    public var planReminderMinute: Int?
    /// Minutes after midnight for a notification to reflect on the day; nil sends none.
    public var reflectReminderMinute: Int?
    /// After a focus session, a one-tap question about how it went.
    public var asksSessionQuality: Bool
    /// The built-in palette the app, its widgets and its watch app are drawn in. While a custom
    /// palette is in use, the built-in one closest to it: versions without custom palettes draw
    /// in that.
    public var palette: ThemePalette
    /// Palettes made in Settings, oldest first.
    public var customPalettes: [CustomPalette]
    /// The custom palette in use, if one is.
    public var customPaletteID: UUID?

    public init(defaultFocusMinutes: Int = 25, celebratesCompletion: Bool = true, playsSounds: Bool = true, remindersEnabled: Bool = true,
                showsTimerInMenuBar: Bool = true, streakNudgesEnabled: Bool = true, streakNudgeMinute: Int = 20 * 60,
                weeklyRecapEnabled: Bool = true, focusSound: FocusSound = .off, focusSoundVolume: Double = 0.4,
                pomodoro: PomodoroSettings = PomodoroSettings(), journalPromptsEnabled: Bool = true, asksSessionQuality: Bool = true,
                palette: ThemePalette = .standard, customPalettes: [CustomPalette] = [], customPaletteID: UUID? = nil,
                planReminderMinute: Int? = nil, reflectReminderMinute: Int? = nil) {
        self.defaultFocusMinutes = defaultFocusMinutes
        self.celebratesCompletion = celebratesCompletion
        self.playsSounds = playsSounds
        self.remindersEnabled = remindersEnabled
        self.showsTimerInMenuBar = showsTimerInMenuBar
        self.streakNudgesEnabled = streakNudgesEnabled
        self.streakNudgeMinute = streakNudgeMinute
        self.weeklyRecapEnabled = weeklyRecapEnabled
        self.focusSound = focusSound
        self.focusSoundVolume = focusSoundVolume
        self.pomodoro = pomodoro
        self.journalPromptsEnabled = journalPromptsEnabled
        self.asksSessionQuality = asksSessionQuality
        self.palette = palette
        self.customPalettes = customPalettes
        self.customPaletteID = customPaletteID
        self.planReminderMinute = planReminderMinute.flatMap(Self.minuteOfDay)
        self.reflectReminderMinute = reflectReminderMinute.flatMap(Self.minuteOfDay)
    }

    /// `minute` if it's a minute of the day, from 0 (midnight) to 1439 (23:59).
    static func minuteOfDay(_ minute: Int) -> Int? {
        (0..<24 * 60).contains(minute) ? minute : nil
    }

    /// The palette everything is drawn in: the custom one in use, or the built-in one.
    public var activePalette: Palette {
        if let customPaletteID, let custom = customPalettes.first(where: { $0.id == customPaletteID }) {
            return Palette(custom)
        }
        return Palette(palette)
    }

    /// The custom palette in use, if one is and it still exists.
    public var activeCustomPalette: CustomPalette? {
        customPaletteID.flatMap { id in customPalettes.first { $0.id == id } }
    }

    /// Draws in a built-in palette.
    public mutating func choose(_ palette: ThemePalette) {
        self.palette = palette
        customPaletteID = nil
    }

    /// Saves `custom`, adding it or replacing the one with its id, and draws in it.
    public mutating func choose(_ custom: CustomPalette) {
        save(custom)
        customPaletteID = custom.id
        palette = .nearest(to: custom.recipe)
    }

    /// Adds `custom`, or replaces the palette with its id, keeping the choice as it is.
    public mutating func save(_ custom: CustomPalette) {
        if let index = customPalettes.firstIndex(where: { $0.id == custom.id }) {
            customPalettes[index] = custom
        } else {
            customPalettes.append(custom)
        }
        if customPaletteID == custom.id { palette = .nearest(to: custom.recipe) }
    }

    /// Removes a custom palette; if it was in use, the built-in one closest to it takes over.
    public mutating func deleteCustomPalette(_ id: UUID) {
        customPalettes.removeAll { $0.id == id }
        if customPaletteID == id { customPaletteID = nil }
    }

    private enum CodingKeys: String, CodingKey {
        case defaultFocusMinutes, celebratesCompletion, playsSounds, remindersEnabled, showsTimerInMenuBar, streakNudgesEnabled, streakNudgeMinute
        case weeklyRecapEnabled, focusSound, focusSoundVolume, pomodoro, journalPromptsEnabled, asksSessionQuality, palette
        case customPalettes, customPaletteID, planReminderMinute, reflectReminderMinute
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultFocusMinutes = try c.decode(.defaultFocusMinutes, default: 25)
        celebratesCompletion = try c.decode(.celebratesCompletion, default: true)
        playsSounds = try c.decode(.playsSounds, default: true)
        remindersEnabled = try c.decode(.remindersEnabled, default: true)
        showsTimerInMenuBar = try c.decode(.showsTimerInMenuBar, default: true)
        streakNudgesEnabled = try c.decode(.streakNudgesEnabled, default: true)
        streakNudgeMinute = try c.decode(.streakNudgeMinute, default: 20 * 60)
        weeklyRecapEnabled = try c.decode(.weeklyRecapEnabled, default: true)
        // An unknown sound from a newer version plays nothing rather than failing the file.
        focusSound = (try? c.decode(.focusSound, default: .off)) ?? .off
        focusSoundVolume = min(1, max(0, try c.decode(.focusSoundVolume, default: 0.4)))
        pomodoro = try c.decode(.pomodoro, default: PomodoroSettings())
        journalPromptsEnabled = try c.decode(.journalPromptsEnabled, default: true)
        asksSessionQuality = try c.decode(.asksSessionQuality, default: true)
        // A palette an earlier version had opens in the closest one there is now; one from a
        // newer version draws in the default rather than failing the file.
        palette = (try? c.decode(.palette, default: .standard)) ?? .standard
        // A damaged custom palette is dropped, not the rest.
        customPalettes = (try? c.decodeLossy(.customPalettes)) ?? []
        customPaletteID = (try? c.decodeIfPresent(UUID.self, forKey: .customPaletteID)) ?? nil
        // A time that isn't a minute of the day sends no reminder rather than failing the file.
        planReminderMinute = (try? c.decodeIfPresent(Int.self, forKey: .planReminderMinute)).flatMap(Self.minuteOfDay)
        reflectReminderMinute = (try? c.decodeIfPresent(Int.self, forKey: .reflectReminderMinute)).flatMap(Self.minuteOfDay)
    }
}

/// Everything Momentum persists. The app and its widgets share one copy through the app group.
public struct AppData: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public var version: Int
    public var goals: [Goal]
    public var entries: [LogEntry]
    public var session: FocusSession?
    /// A break between Pomodoro blocks.
    public var rest: RestPeriod?
    public var preferences: Preferences
    /// Daily plans and reflections, oldest first.
    public var journal: [JournalEntry]
    /// Achievement id -> when it was earned.
    public var achievements: [String: Date]
    /// The groups made or edited; categories make the rest (see `allGroups`).
    public var groups: [GoalGroup]
    public var projects: [Project]
    public var notes: [Note]
    /// The board's columns as edited; none means the defaults (see `columns`).
    public var boardColumns: [BoardColumn]
    /// Where goals, projects and notes sit on the board; an item without one is in "No status".
    public var boardCards: [BoardCard]
    /// Change stamps and deletions, for merging copies from other devices.
    public var sync: SyncState

    public init(goals: [Goal] = [], entries: [LogEntry] = [], session: FocusSession? = nil, rest: RestPeriod? = nil,
                preferences: Preferences = Preferences(), journal: [JournalEntry] = [], achievements: [String: Date] = [:],
                groups: [GoalGroup] = [], projects: [Project] = [], notes: [Note] = [], boardColumns: [BoardColumn] = [],
                boardCards: [BoardCard] = [], sync: SyncState = SyncState()) {
        self.version = Self.currentVersion
        self.goals = goals
        self.entries = entries
        self.session = session
        self.rest = rest
        self.preferences = preferences
        self.journal = journal
        self.achievements = achievements
        self.groups = groups
        self.projects = projects
        self.notes = notes
        self.boardColumns = boardColumns
        self.boardCards = boardCards
        self.sync = sync
    }

    private enum CodingKeys: String, CodingKey {
        case version, goals, entries, session, rest, preferences, journal, achievements, groups, projects, notes, boardColumns,
             boardCards, sync
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(.version, default: Self.currentVersion)
        goals = try c.decode(.goals, default: [])
        entries = try c.decode(.entries, default: [])
        session = try c.decodeIfPresent(FocusSession.self, forKey: .session)
        rest = try? c.decodeIfPresent(RestPeriod.self, forKey: .rest)
        preferences = try c.decode(.preferences, default: Preferences())
        journal = try c.decodeLossy(.journal)
        achievements = try c.decode(.achievements, default: [:])
        // Absent before groups and projects; a damaged one is dropped, not the file.
        groups = (try? c.decodeLossy(.groups)) ?? []
        projects = (try? c.decodeLossy(.projects)) ?? []
        // Absent before notes and the board.
        notes = (try? c.decodeLossy(.notes)) ?? []
        boardColumns = (try? c.decodeLossy(.boardColumns)) ?? []
        boardCards = (try? c.decodeLossy(.boardCards)) ?? []
        sync = (try? c.decode(.sync, default: SyncState())) ?? SyncState()
    }
}
