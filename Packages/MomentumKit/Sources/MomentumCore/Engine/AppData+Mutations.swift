import Foundation

// MARK: - Goals

extension AppData {
    public func goal(_ id: UUID) -> Goal? {
        goals.first { $0.id == id }
    }

    /// Inserts a new goal or replaces the stored one with the same id.
    public mutating func upsert(_ goal: Goal) {
        if let index = goals.firstIndex(where: { $0.id == goal.id }) {
            goals[index] = goal
        } else {
            goals.append(goal)
        }
    }

    public mutating func updateGoal(_ id: UUID, _ change: (inout Goal) -> Void) {
        guard let index = goals.firstIndex(where: { $0.id == id }) else { return }
        change(&goals[index])
    }

    /// Removes a goal with all of its history.
    public mutating func deleteGoal(_ id: UUID) {
        goals.removeAll { $0.id == id }
        entries.removeAll { $0.goalID == id }
        if session?.goalID == id { session = nil }
        if rest?.goalID == id { rest = nil }
        boardCards.removeAll { $0.id == id }
    }

    /// Whether `sourceID`'s history can move into `targetID`: two different goals that count the
    /// same way (time with time, an amount with the same unit), with no timer or break running on
    /// the one that would go.
    public func canCombine(_ sourceID: UUID, into targetID: UUID) -> Bool {
        guard sourceID != targetID, let source = goal(sourceID), let target = goal(targetID), source.kind == target.kind,
              session?.goalID != sourceID, rest?.goalID != sourceID else { return false }
        guard source.kind == .amount else { return true }
        func normalized(_ unit: String) -> String { unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return normalized(source.unit) == normalized(target.unit)
    }

    /// Moves everything recorded on `sourceID` into `targetID` and removes it, for two copies of
    /// one goal (made on two devices before they synced). Its log entries move over unchanged but
    /// for their goal, its milestones, books and links join the target's, goals stacked after it
    /// and days that made it a priority follow the target. The target keeps its own name, target,
    /// schedule, color, breaks, challenge and reminder.
    public mutating func combineGoal(_ sourceID: UUID, into targetID: UUID) {
        guard canCombine(sourceID, into: targetID), let source = goal(sourceID) else { return }
        for index in entries.indices where entries[index].goalID == sourceID {
            entries[index].goalID = targetID
        }
        updateGoal(targetID) { target in
            let milestones = Set(target.milestones.map(\.id))
            target.milestones += source.milestones.filter { !milestones.contains($0.id) }
            let books = Set(target.books.map(\.id))
            target.books += source.books.filter { !books.contains($0.id) }
            let links = Set(target.links.map(\.url))
            target.links += source.links.filter { !links.contains($0.url) }
        }
        for index in goals.indices where goals[index].stackAfter == sourceID {
            goals[index].stackAfter = goals[index].id == targetID ? nil : targetID
        }
        for index in journal.indices where journal[index].priorities.contains(sourceID) {
            var seen = Set<UUID>()
            journal[index].priorities = journal[index].priorities
                .map { $0 == sourceID ? targetID : $0 }
                .filter { seen.insert($0).inserted }
        }
        // Not `deleteGoal`, which would take the entries just moved with it.
        goals.removeAll { $0.id == sourceID }
    }

    /// Copies a goal's settings, links, milestones and books (reset to unread), without history.
    @discardableResult
    public mutating func duplicateGoal(_ id: UUID, at now: Date = .now) -> Goal? {
        guard let original = goal(id), let index = goals.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID()
        copy.name = "\(original.name) copy"
        copy.createdAt = now
        copy.archivedAt = nil
        copy.breaks = []
        copy.challenge = nil
        copy.milestones = original.milestones.map { Milestone(title: $0.title, dueDate: $0.dueDate) }
        copy.books = original.books.map { Book(title: $0.title, author: $0.author, totalPages: $0.totalPages, link: $0.link, addedAt: now) }
        copy.links = original.links.map { GoalLink(title: $0.title, url: $0.url, bookmark: $0.bookmark, opensWithFocus: $0.opensWithFocus) }
        goals.insert(copy, at: index + 1)
        return copy
    }

    /// Reorders goals the way `List.onMove` reports it.
    public mutating func moveGoals(fromOffsets source: IndexSet, toOffset destination: Int) {
        goals.move(fromOffsets: source, toOffset: destination)
    }

    public mutating func archiveGoal(_ id: UUID, at now: Date = .now) {
        if session?.goalID == id { stopFocus(at: now) }
        updateGoal(id) { $0.archivedAt = now }
    }

    public mutating func unarchiveGoal(_ id: UUID) {
        updateGoal(id) { $0.archivedAt = nil }
    }

    /// Starts a break that protects the streak from the start of today through the end of
    /// `until`'s day, or indefinitely. Whole days, since streaks judge days by their start.
    public mutating func startBreak(for id: UUID, until: Date?, at now: Date = .now, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let end = until.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) } ?? .distantFuture
        guard end > now else { return }
        updateGoal(id) { goal in
            goal.breaks.removeAll { $0.end > now && $0.start <= now }
            goal.breaks.append(DateInterval(start: start, end: end))
        }
    }

    /// Ends the break in effect, keeping it in the history so past days stay protected.
    public mutating func endBreak(for id: UUID, at now: Date = .now) {
        updateGoal(id) { goal in
            goal.breaks = goal.breaks.compactMap { interval in
                guard interval.start <= now && now < interval.end else { return interval }
                return interval.start < now ? DateInterval(start: interval.start, end: now) : nil
            }
        }
    }
}

// MARK: - Logging

extension AppData {
    /// The most one entry can record, either way: far beyond any real amount, and small enough
    /// that every sum and display of it stays a valid number.
    public static let entryLimit: Double = 1_000_000_000

    /// Records progress. Zero amounts are ignored; negative ones are corrections. An amount that
    /// isn't a number, or is beyond `entryLimit`, is refused. A `duration` is kept for progress
    /// that isn't time itself (a workout, a run); a time goal's amount is already its duration.
    @discardableResult
    public mutating func log(_ amount: Double, for goalID: UUID, at date: Date = .now, note: String = "", source: LogEntry.Source = .manual,
                             bookID: UUID? = nil, duration: TimeInterval? = nil) -> LogEntry? {
        guard amount != 0, amount.isFinite, abs(amount) <= Self.entryLimit, let goal = goal(goalID) else { return nil }
        let entry = LogEntry(goalID: goalID, date: date, amount: amount, source: source, note: note, bookID: bookID,
                             duration: goal.kind == .time ? nil : duration)
        entries.append(entry)
        return entry
    }

    /// The one-tap action for a goal: a check-in, its quick-add step, the next milestone,
    /// or progress in what it follows (pages in the current book, a lesson in the course).
    public mutating func quickAdd(to goalID: UUID, at now: Date = .now) {
        guard let goal = goal(goalID) else { return }
        switch goal.kind {
        case .milestones:
            completeNextMilestone(in: goalID, at: now)
        case .books:
            if let book = goal.currentBook {
                logPages(Int(goal.quickAddStep.rounded()), in: book.id, of: goalID, at: now)
            }
        case .time, .count, .amount:
            logReading(goal.quickAddStep, for: goalID, at: now)
        }
    }

    /// Logs an amount on a goal; on a goal that follows something (`Goal.follows`) with an item in
    /// progress, it's progress in that item, and the item's position moves with it: pages read in
    /// the book, lessons done in the course, episodes watched, time watched in the video. The whole
    /// amount counts toward the goal, whatever's left of the item (the rest goes to the next one);
    /// the position stops at the end, and the item is finished there. Timer sessions don't come
    /// through here, so they never move a video's position.
    @discardableResult
    public mutating func logReading(_ amount: Double, for goalID: UUID, at date: Date = .now, note: String = "",
                                    duration: TimeInterval? = nil) -> LogEntry? {
        guard let goal = goal(goalID), goal.follows != nil, let book = goal.currentBook else {
            return log(amount, for: goalID, at: date, note: note, duration: duration)
        }
        guard let entry = log(amount, for: goalID, at: date, note: note, bookID: book.id, duration: duration) else { return nil }
        let moved = max(0, book.currentPage + Int(min(max(amount, -1_000_000), 1_000_000).rounded()))
        // A page count that isn't positive (a damaged import) is no page count.
        let total = book.totalPages.flatMap { $0 > 0 ? $0 : nil }
        let page = total.map { min($0, moved) } ?? moved
        updateBook(book.id, in: goalID) { $0.currentPage = page }
        if let total, page >= total {
            finishBook(book.id, in: goalID, at: date)
        }
        return entry
    }

    public mutating func deleteEntry(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func updateEntry(_ entry: LogEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index] = entry
    }
}

// MARK: - Focus sessions

extension AppData {
    /// Starts a session, first saving any session already running. Only time goals have
    /// sessions: their amounts are seconds, which other kinds would misread as their own unit.
    /// Starting during a Pomodoro break ends the break; on the same goal it continues the cycle.
    public mutating func startFocus(on goalID: UUID, planned: TimeInterval? = nil, at now: Date = .now, calendar: Calendar = .current) {
        guard goal(goalID)?.kind == .time else { return }
        stopFocus(at: now, calendar: calendar)
        let block = rest.flatMap { $0.goalID == goalID ? $0.nextBlock : nil } ?? 1
        rest = nil
        session = FocusSession(goalID: goalID, plannedDuration: planned, start: now, block: block, timeZone: calendar.timeZone.identifier)
    }

    public mutating func pauseFocus(at now: Date = .now) {
        guard var current = session, let since = current.runningSince else { return }
        current.segments.append(DateInterval(start: since, end: max(since, now)))
        current.runningSince = nil
        session = current
    }

    public mutating func resumeFocus(at now: Date = .now) {
        guard var current = session, current.runningSince == nil else { return }
        current.runningSince = now
        session = current
    }

    public mutating func togglePauseFocus(at now: Date = .now) {
        if session?.isRunning == true { pauseFocus(at: now) } else { resumeFocus(at: now) }
    }

    /// Stops the session and logs its time: one entry per calendar day it touched, so a session
    /// across midnight credits both days. Sessions under a second are dropped.
    @discardableResult
    public mutating func stopFocus(at now: Date = .now, calendar: Calendar = .current) -> [LogEntry] {
        guard let finished = session else { return [] }
        session = nil
        // Seconds only mean something to a time goal; one changed to another kind mid-session
        // (or deleted) gets nothing rather than seconds read as its own unit.
        guard goal(finished.goalID)?.kind == .time else { return [] }
        // The days of the time zone the session started in: every device that stops it (each
        // finishing the same Pomodoro block, say) then logs the same pieces under the same ids,
        // wherever the device is.
        var days = calendar
        if let zone = finished.timeZone.flatMap(TimeZone.init(identifier:)) { days.timeZone = zone }
        var perDay: [Date: (start: Date, seconds: Double)] = [:]
        for segment in finished.allSegments(at: now) {
            // A stop dated before a later pause (settling a merge) counts only up to the stop.
            let segmentEnd = min(segment.end, max(now, segment.start))
            var cursor = segment.start
            while cursor < segmentEnd {
                let dayStart = days.startOfDay(for: cursor)
                let dayEnd = days.date(byAdding: .day, value: 1, to: dayStart) ?? segmentEnd
                let end = min(dayEnd, segmentEnd)
                let existing = perDay[dayStart]
                perDay[dayStart] = (min(existing?.start ?? cursor, cursor), (existing?.seconds ?? 0) + end.timeIntervalSince(cursor))
                cursor = end
            }
        }
        let logged = perDay.values
            .filter { $0.seconds >= 1 }
            .sorted { $0.start < $1.start }
            .map { piece in
                LogEntry(id: Self.timerEntryID(goal: finished.goalID, sessionStart: finished.startedAt, day: days.startOfDay(for: piece.start)),
                         goalID: finished.goalID, date: piece.start, amount: piece.seconds.rounded(), source: .timer, note: finished.note)
            }
        entries.append(contentsOf: logged)
        return logged
    }

    /// The id of the entry a session logs for one day: the same on every device that stops the
    /// same session, so if two of them do (each finishing the Pomodoro block, say), a sync merge
    /// keeps one entry instead of counting the time twice.
    static func timerEntryID(goal: UUID, sessionStart: Date, day: Date) -> UUID {
        func mix(_ value: UInt64) -> UInt64 {
            var z = value &+ 0x9E37_79B9_7F4A_7C15
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        let bytes = goal.uuid
        let high = withUnsafeBytes(of: bytes) { $0.load(fromByteOffset: 0, as: UInt64.self) }
        let low = withUnsafeBytes(of: bytes) { $0.load(fromByteOffset: 8, as: UInt64.self) }
        let start = UInt64(bitPattern: Int64((sessionStart.timeIntervalSince1970 * 1000).rounded()))
        let dayBits = UInt64(bitPattern: Int64(day.timeIntervalSince1970.rounded()))
        let first = mix(high ^ mix(start))
        var second = mix(low ^ mix(dayBits ^ first))
        // Mark it a version 4, RFC 4122 UUID like any other.
        var head = first
        head = (head & ~(0xF000 as UInt64)) | 0x4000
        // Byte 8, the top byte of the second half once stored big-endian, holds the variant.
        second = (second & ~(UInt64(0xC0) << 56)) | (UInt64(0x80) << 56)
        var raw = (head.bigEndian, second.bigEndian)
        return withUnsafeBytes(of: &raw) { pointer in
            let b = Array(pointer)
            return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        }
    }

    /// Stops the session if it's still the one that started at `start` on `goalID`. For a stop from
    /// something that showed one session, such as a notification: by the time it's tapped, that
    /// session may have ended and another one begun.
    @discardableResult
    public mutating func stopFocus(startedAt start: Date, on goalID: UUID, at now: Date = .now, calendar: Calendar = .current) -> [LogEntry] {
        guard hasSession(startedAt: start, on: goalID) else { return [] }
        return stopFocus(at: now, calendar: calendar)
    }

    /// Adds `minutes` to the planned length of the session that started at `start` on `goalID`,
    /// if it's still the one there.
    public mutating func extendFocus(startedAt start: Date, on goalID: UUID, by minutes: Int) {
        guard hasSession(startedAt: start, on: goalID), let planned = session?.plannedDuration else { return }
        session?.plannedDuration = planned + Double(minutes) * 60
    }

    /// Whether the session, running or paused, is the one that started at `start` on `goalID`.
    func hasSession(startedAt start: Date, on goalID: UUID) -> Bool {
        guard let session, session.goalID == goalID else { return false }
        return abs(session.startedAt.timeIntervalSince(start)) < 0.001
    }

    public mutating func discardFocus() {
        session = nil
    }

    /// Stops the goal's running session, or starts one at the goal's default length.
    public mutating func toggleFocus(on goalID: UUID, at now: Date = .now, calendar: Calendar = .current) {
        if session?.goalID == goalID {
            stopFocus(at: now, calendar: calendar)
        } else {
            startFocus(on: goalID, planned: defaultFocusLength(for: goalID), at: now, calendar: calendar)
        }
    }

    /// The length a one-tap start uses: the goal's own, or with Pomodoro on, the default block.
    public func defaultFocusLength(for goalID: UUID) -> TimeInterval? {
        if let minutes = goal(goalID)?.focusMinutes { return Double(minutes) * 60 }
        return preferences.pomodoro.isEnabled ? Double(preferences.defaultFocusMinutes) * 60 : nil
    }

    /// The time goal a one-tap "focus" should start: the one timed most recently,
    /// else the first active time goal.
    public var suggestedFocusGoal: Goal? {
        let timeGoals = goals.filter { $0.kind == .time && !$0.isArchived }
        let lastTimed = entries.filter { $0.source == .timer }.max { $0.date < $1.date }?.goalID
        return timeGoals.first { $0.id == lastTimed } ?? timeGoals.first
    }

    public mutating func setSessionNote(_ note: String) {
        session?.note = note
    }
}

// MARK: - Milestones

extension AppData {
    public mutating func addMilestone(_ title: String, dueDate: Date? = nil, to goalID: UUID) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        updateGoal(goalID) { $0.milestones.append(Milestone(title: trimmed, dueDate: dueDate)) }
    }

    public mutating func toggleMilestone(_ milestoneID: UUID, in goalID: UUID, at now: Date = .now) {
        updateGoal(goalID) { goal in
            guard let index = goal.milestones.firstIndex(where: { $0.id == milestoneID }) else { return }
            goal.milestones[index].completedAt = goal.milestones[index].isDone ? nil : now
        }
    }

    public mutating func completeNextMilestone(in goalID: UUID, at now: Date = .now) {
        updateGoal(goalID) { goal in
            guard let index = goal.milestones.firstIndex(where: { !$0.isDone }) else { return }
            goal.milestones[index].completedAt = now
        }
    }

    public mutating func updateMilestone(_ milestone: Milestone, in goalID: UUID) {
        updateGoal(goalID) { goal in
            guard let index = goal.milestones.firstIndex(where: { $0.id == milestone.id }) else { return }
            goal.milestones[index] = milestone
        }
    }

    public mutating func removeMilestone(_ milestoneID: UUID, from goalID: UUID) {
        updateGoal(goalID) { $0.milestones.removeAll { $0.id == milestoneID } }
    }

    public mutating func moveMilestones(in goalID: UUID, fromOffsets source: IndexSet, toOffset destination: Int) {
        updateGoal(goalID) { $0.milestones.move(fromOffsets: source, toOffset: destination) }
    }
}

// MARK: - Links

extension AppData {
    public mutating func upsertLink(_ link: GoalLink, in goalID: UUID) {
        updateGoal(goalID) { goal in
            if let index = goal.links.firstIndex(where: { $0.id == link.id }) {
                goal.links[index] = link
            } else {
                goal.links.append(link)
            }
        }
    }

    public mutating func removeLink(_ linkID: UUID, from goalID: UUID) {
        updateGoal(goalID) { $0.links.removeAll { $0.id == linkID } }
    }

    public mutating func moveLinks(in goalID: UUID, fromOffsets source: IndexSet, toOffset destination: Int) {
        updateGoal(goalID) { $0.links.move(fromOffsets: source, toOffset: destination) }
    }
}

// MARK: - Books

extension AppData {
    public mutating func upsertBook(_ book: Book, in goalID: UUID) {
        updateGoal(goalID) { goal in
            if let index = goal.books.firstIndex(where: { $0.id == book.id }) {
                goal.books[index] = book
            } else {
                goal.books.append(book)
            }
        }
    }

    public mutating func removeBook(_ bookID: UUID, from goalID: UUID) {
        updateGoal(goalID) { $0.books.removeAll { $0.id == bookID } }
        entries.removeAll { $0.goalID == goalID && $0.bookID == bookID }
    }

    /// Starts a book. A finished book is read again as a new copy from page one, so its original
    /// finish still counts.
    public mutating func startReading(_ bookID: UUID, in goalID: UUID, at now: Date = .now) {
        guard let book = goal(goalID)?.books.first(where: { $0.id == bookID }) else { return }
        if book.status == .finished {
            let reread = Book(title: book.title, author: book.author, totalPages: book.totalPages, status: .reading, notes: "",
                              link: book.link, coverURL: book.coverURL, addedAt: now, startedAt: now)
            upsertBook(reread, in: goalID)
            return
        }
        updateBook(bookID, in: goalID) { book in
            book.status = .reading
            book.startedAt = book.startedAt ?? now
            book.finishedAt = nil
        }
    }

    /// Marks a book finished, logging any pages between the bookmark and the end.
    public mutating func finishBook(_ bookID: UUID, in goalID: UUID, rating: Int? = nil, at now: Date = .now) {
        guard let book = goal(goalID)?.books.first(where: { $0.id == bookID }) else { return }
        if let total = book.totalPages, total > book.currentPage {
            log(Double(total - book.currentPage), for: goalID, at: now, bookID: bookID)
        }
        updateBook(bookID, in: goalID) { book in
            book.status = .finished
            book.startedAt = book.startedAt ?? now
            book.finishedAt = now
            if let total = book.totalPages { book.currentPage = total }
            if let rating { book.rating = rating }
        }
    }

    public mutating func abandonBook(_ bookID: UUID, in goalID: UUID) {
        updateBook(bookID, in: goalID) { $0.status = .abandoned }
    }

    /// Logs pages read and moves the bookmark. Starts the book if it was unread, and finishes it
    /// on reaching the last page.
    public mutating func logPages(_ pages: Int, in bookID: UUID, of goalID: UUID, at now: Date = .now, note: String = "") {
        guard pages != 0, let book = goal(goalID)?.books.first(where: { $0.id == bookID }) else { return }
        let target = max(0, book.currentPage + min(max(pages, -1_000_000), 1_000_000))
        let newPage = book.totalPages.map { min($0, target) } ?? target
        let delta = newPage - book.currentPage
        guard delta != 0 else { return }
        log(Double(delta), for: goalID, at: now, note: note, bookID: bookID)
        updateBook(bookID, in: goalID) { book in
            book.currentPage = newPage
            if book.status == .wantToRead { book.status = .reading }
            book.startedAt = book.startedAt ?? now
        }
        if let total = book.totalPages, newPage >= total, book.status != .finished {
            finishBook(bookID, in: goalID, at: now)
        }
    }

    /// Moves the bookmark to `page`, logging the difference. On a goal that follows a course, a
    /// series or a video, it's the position in the goal's own unit: "finished lesson 7", "watched
    /// up to episode 5", or the second a video was watched up to.
    public mutating func setPage(_ page: Int, in bookID: UUID, of goalID: UUID, at now: Date = .now, note: String = "") {
        guard let book = goal(goalID)?.books.first(where: { $0.id == bookID }) else { return }
        logPages(page - book.currentPage, in: bookID, of: goalID, at: now, note: note)
    }

    private mutating func updateBook(_ bookID: UUID, in goalID: UUID, _ change: (inout Book) -> Void) {
        updateGoal(goalID) { goal in
            guard let index = goal.books.firstIndex(where: { $0.id == bookID }) else { return }
            change(&goal.books[index])
        }
    }
}

// MARK: - Collection helpers

extension Array {
    /// Reorders like SwiftUI's `move(fromOffsets:toOffset:)`, without depending on SwiftUI.
    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { self[$0] }
        let insertion = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) { remove(at: index) }
        insert(contentsOf: moving, at: Swift.min(Swift.max(0, insertion), count))
    }
}
