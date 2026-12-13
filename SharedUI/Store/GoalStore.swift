import MomentumCore
import Observation
import OSLog
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum Route: Hashable {
    case today
    case journal
    case insights
    case awards
    case goal(UUID)
    case project(UUID)
}

enum SheetRoute: Identifiable {
    case quickActions
    case newGoal
    /// To-dos from saved videos, screenshots or a caption, with a link to keep on them.
    case importTodos(link: URL?)
    case editGoal(Goal)
    case log(goalID: UUID, entry: LogEntry? = nil, day: Date? = nil)
    case link(goalID: UUID, link: GoalLink?)
    case book(goalID: UUID, book: Book?)
    case share(Goal)
    /// The morning plan, or the evening reflection, for a day.
    case plan(DayID)
    case reflect(DayID)
    /// The last seven days, looked back on.
    case review
    /// A group to edit, or nil for a new one.
    case group(GoalGroup?)
    /// A project to edit, or nil for a new one in `groupID`.
    case project(Project?, groupID: UUID?)

    var id: String {
        switch self {
        case .quickActions: "quick-actions"
        case .newGoal: "new"
        case .importTodos: "import-todos"
        case .editGoal(let goal): "edit-\(goal.id)"
        case .log(let id, let entry, let day): "log-\(id)-\(entry?.id.uuidString ?? "new")-\(day?.timeIntervalSince1970 ?? 0)"
        case .link(let goal, let link): "link-\(goal)-\(link?.id.uuidString ?? "new")"
        case .book(let goal, let book): "book-\(goal)-\(book?.id.uuidString ?? "new")"
        case .share(let goal): "share-\(goal.id)"
        case .plan(let day): "plan-\(day)"
        case .reflect(let day): "reflect-\(day)"
        case .review: "review"
        case .group(let group): "group-\(group?.id.uuidString ?? "new")"
        case .project(let project, let group): "project-\(project?.id.uuidString ?? "new-\(group?.uuidString ?? "")")"
        }
    }
}

/// One goal about to go into another, awaiting confirmation.
struct GoalCombination: Equatable {
    let source: Goal
    let target: Goal
}

/// A goal that just reached its target, for the celebration overlay.
struct Celebration: Identifiable, Equatable {
    let id = UUID()
    let goal: Goal
    /// The goal stacked after it, offered next.
    var next: Goal?
}

/// A brief banner at the top of the window.
struct Toast: Identifiable, Equatable {
    enum Kind: Equatable {
        case achievement(Achievement)
        /// Several earned at once, as on first launch after an update.
        case achievements(Int)
        case message(title: String, detail: String, symbol: String)
    }

    let id = UUID()
    let kind: Kind
}

/// The app's single source of truth.
///
/// Every change goes through `perform`, which writes the shared data file (so the widgets see
/// it), rebuilds the progress engine, registers undo, and runs side effects. Changes the widgets
/// make are picked up by watching the data folder.
@MainActor
@Observable
final class GoalStore {
    private(set) var data: AppData
    private(set) var engine: ProgressEngine
    /// The palette everything is drawn in, built-in or custom. Worked out only when the palette
    /// preferences change, since a custom palette is generated each time.
    private(set) var palette: Palette
    /// Refreshed on every change and when the day rolls over; live counters use `TimelineView`.
    private(set) var now = Date()
    var route: Route? = .today
    var sheet: SheetRoute?
    /// A project the next new goal goes into, when it was started from that project's page.
    var newGoalProjectID: UUID?
    var celebration: Celebration?
    var toast: Toast?
    /// The user's latest change, for haptics.
    private(set) var haptic: HapticEvent?
    /// A focus session that just ended, to ask how it went.
    var sessionRating: SessionRating?
    /// The full-screen focus mode.
    var isFocusModePresented = false
    /// Coach tips dismissed today.
    private(set) var dismissedTips: Set<String> = []
    /// A goal awaiting delete confirmation.
    var confirmingDelete: Goal?
    /// Two goals awaiting confirmation that the first goes into the second.
    var confirmingCombine: GoalCombination?
    /// Text typed in the sidebar search field.
    var searchText = ""
    /// The categories the current macOS Focus asks for, if a Focus filter is on.
    private(set) var focusFilter: FocusFilter?
    /// A Focus filter the user chose to see past ("Show all") until it changes.
    var ignoredFocusFilter: FocusFilter?

    /// Told about every change, with the rebuilt engine, and when the day turns: the iPhone app
    /// passes it on to the watch.
    @ObservationIgnored var onChange: ((ProgressEngine) -> Void)?

    /// The main window's undo manager, attached by the root view.
    @ObservationIgnored weak var undoManager: UndoManager?

    @ObservationIgnored let effects: SideEffects
    /// Syncing through a shared folder; nil for previews.
    @ObservationIgnored private(set) var sync: FolderSync?
    @ObservationIgnored private let persistence: DataPersistence
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var dayTimer: Timer?
    @ObservationIgnored private var pomodoroTimer: Timer?
    @ObservationIgnored private var toastQueue: [Toast] = []
    @ObservationIgnored private var lastUnreadableWarning = Date.distantPast
    @ObservationIgnored private var isHandingOffToast = false
    /// The day the store last saw, to notice midnight. Kept apart from `now`, which every change
    /// refreshes and so can't tell that the day turned.
    @ObservationIgnored private var currentDay = Calendar.current.startOfDay(for: .now)
    @ObservationIgnored private var tipsCache: (key: String, tips: [CoachTip])?
    @ObservationIgnored private var achievementTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The data file's modification date as of the last read or write by this app.
    @ObservationIgnored private var knownModification: Date?
    @ObservationIgnored private let logger = Logger(subsystem: "dev.momentum.app", category: "GoalStore")

    init(persistence: DataPersistence = SharedFilePersistence(), effects: SideEffects? = nil) {
        let snapshot = persistence.load()
        let initial = snapshot.data
        self.persistence = persistence
        self.knownModification = snapshot.modification
        self.data = initial
        let palette = initial.preferences.activePalette
        self.palette = palette
        ActivePalette.current = palette
        self.engine = ProgressEngine(data: initial)
        self.effects = effects ?? SideEffects()
        self.focusFilter = persistence.watchedDirectory == nil ? nil : SharedStore.loadFocusFilter()
        self.effects.attach(to: self)
        self.effects.start(with: initial, engine: engine)
        dismissedTips = Self.loadDismissedTips(on: .now)
        watchForExternalChanges()
        startDayTimer()
        advancePomodoro()
        schedulePomodoro()
        recordAchievements()
        if persistence.watchedDirectory != nil {
            sync = FolderSync(store: self)
            #if os(iOS)
            LiveActivitySync.catchUpHandler = { FolderSync.catchUpFromFolder() }
            LiveActivitySync.publishHandler = { FolderSync.publish() }
            #endif
            // The widgets may still show a timeline from an earlier build, or placeholders after
            // reloads the system gave up on; opening the app redraws them.
            SharedStore.reloadWidgets()
        }
        persistence.backUpDaily()
        warnIfUnreadable()
        #if os(macOS)
        let becameActive = NSApplication.didBecomeActiveNotification
        #else
        let becameActive = UIApplication.didBecomeActiveNotification
        #endif
        observers.append(NotificationCenter.default.addObserver(forName: becameActive, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // A time zone change while the app was suspended isn't announced on return.
                self?.followTimeZone()
                self?.reload()
                self?.sync?.pull()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.followTimeZone() }
        })
    }

    /// Days start and end in the device's time zone. After it changes (on a trip), the engine and
    /// the day timer would go on counting in the old one until the data next changed: rebuild
    /// them now, and start the day over as if it had turned.
    private func followTimeZone() {
        NSTimeZone.resetSystemTimeZone()
        guard TimeZone.current != engine.calendar.timeZone else { return }
        engine = ProgressEngine(data: data)
        tipsCache = nil
        now = .now
        currentDay = engine.calendar.startOfDay(for: now)
        dismissedTips = Self.loadDismissedTips(on: now)
        effects.dayDidChange(engine: engine)
        onChange?(engine)
        if persistence.watchedDirectory != nil { SharedStore.reloadWidgets() }
    }

    /// An in-memory store with demo data, for previews and screenshots.
    static func preview(_ data: AppData = .demo()) -> GoalStore {
        GoalStore(persistence: InMemoryPersistence(data), effects: SideEffects(isEnabled: false))
    }

    // MARK: - Changing data

    /// Applies a change, saves it, and registers it for undo under `undoName`.
    ///
    /// Undo reverses only what this change touched (see `DataPatch`), so anything changed since,
    /// by a widget, Shortcuts or another action, survives it.
    func perform(_ undoName: String? = nil, _ change: (inout AppData) -> Void) {
        let result = persistence.update(change)
        knownModification = result.modification
        warnIfUnreadable()
        if let event = HapticEvent(from: result.before, to: result.after) { haptic = event }
        askHowItWent(from: result.before, to: result.after)
        if let undoName {
            let patch = DataPatch(from: result.before, to: result.after)
            if !patch.isEmpty { registerUndo(patch, name: undoName) }
        }
        apply(result.after, userInitiated: true)
    }

    /// Picks up changes made by the widgets or Shortcuts. The folder watcher also fires for the
    /// app's own saves; those leave the file as the app last saw it, so they are skipped.
    func reload() {
        refreshFocusFilter()
        // A cheap check first; the date that counts is the one read with the data.
        if let modification = persistence.modificationDate(), modification == knownModification {
            now = .now
            return
        }
        let snapshot = persistence.load()
        knownModification = snapshot.modification
        apply(snapshot.data, userInitiated: false)
        warnIfUnreadable()
    }

    /// Says so when the data file can't be read: the app then shows nothing and saves nothing,
    /// which would otherwise look like lost history or taps that do nothing. At most once a minute.
    private func warnIfUnreadable() {
        guard persistence.isUnreadable, Date().timeIntervalSince(lastUnreadableWarning) > 60 else { return }
        lastUnreadableWarning = Date()
        show(Toast(kind: .message(title: "Momentum can't read your data",
                                  detail: "Nothing is saved over it. Update Momentum, or restore a daily copy in Settings.",
                                  symbol: "exclamationmark.triangle.fill")))
    }

    /// Merges copies of the data from other devices. Not undoable: it brings in what happened
    /// elsewhere rather than doing something here.
    func merge(_ remotes: [AppData]) {
        guard !remotes.isEmpty else { return }
        let merged = persistence.update(stamping: false) { data in
            for remote in remotes { data = SyncMerge.merge(data, remote) }
        }
        // A merge can drop a session running here that no device ended, leave a timer on a goal
        // that's gone, or a session and a break at once. Settling that is a change of this
        // device's own (stamped, so it syncs back out), made before anything here reacts, so the
        // app sees one change: a session that comes straight back never looks stopped and
        // restarted (which would reopen its links and restart its sound).
        var result = merged
        var probe = merged.after
        if probe.settleAfterMerge(from: merged.before) {
            result = persistence.update(stamping: true) { $0.settleAfterMerge(from: merged.before) }
        }
        knownModification = result.modification
        apply(result.after, userInitiated: false, fromAnotherDevice: true)
    }

    /// Replaces all data, e.g. from an import. The previous file is kept as a backup.
    func replaceAll(with newData: AppData) {
        let snapshot = persistence.replace(with: newData)
        knownModification = snapshot.modification
        apply(snapshot.data, userInitiated: false)
    }

    /// Daily backups, newest first.
    var dailyBackups: [URL] { persistence.dailyBackups() }

    /// The Focus filter in effect, unless the user chose to see past it.
    var activeFocusFilter: FocusFilter? {
        guard let focusFilter, focusFilter != ignoredFocusFilter else { return nil }
        return focusFilter
    }

    /// `goals` narrowed by the active Focus filter, keeping a running timer's goal.
    func filteredForFocus(_ goals: [Goal]) -> [Goal] {
        activeFocusFilter?.apply(to: goals, session: data.session) ?? goals
    }

    private func refreshFocusFilter() {
        guard persistence.watchedDirectory != nil else { return }
        let current = SharedStore.loadFocusFilter()
        if current != focusFilter {
            focusFilter = current
            if current == nil { ignoredFocusFilter = nil }
        }
    }

    private func apply(_ newData: AppData, userInitiated: Bool, fromAnotherDevice: Bool = false) {
        now = .now
        guard newData != data else { return }
        let previousData = data
        let before = previousData.preferences
        let after = newData.preferences
        if after.palette != before.palette || after.activeCustomPalette != before.activeCustomPalette {
            // Before the data, so views redrawn for the change already find the new palette.
            let palette = after.activePalette
            ActivePalette.current = palette
            self.palette = palette
            // Views that drew `goal.tint` or the roles redraw too, not only those that read the store.
            PaletteChanges.shared.changed()
        }
        data = newData
        engine = ProgressEngine(data: newData)
        tipsCache = nil
        effects.dataDidChange(from: previousData, to: newData, engine: engine, fromAnotherDevice: fromAnotherDevice)
        if userInitiated { celebrateNewCompletions(from: previousData, to: newData) }
        if case .goal(let id) = route, newData.goal(id) == nil { route = .today }
        if case .project(let id) = route, newData.project(id) == nil { route = .today }
        sync?.localDataDidChange()
        GoalSpotlight.update(from: newData)
        onChange?(engine)
        if previousData.session != newData.session || previousData.rest != newData.rest
            || previousData.preferences.pomodoro != newData.preferences.pomodoro {
            schedulePomodoro()
        }
        recordAchievements()
    }

    // MARK: - Pomodoro

    /// Wakes at the next Pomodoro boundary: the end of a block, or of a break.
    private func schedulePomodoro() {
        pomodoroTimer?.invalidate()
        pomodoroTimer = nil
        guard data.preferences.pomodoro.isEnabled else { return }
        let next = data.session?.plannedEnd ?? data.rest.map(\.end)
        guard let next else { return }
        let timer = Timer(fire: max(next, .now.addingTimeInterval(0.2)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.advancePomodoro() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        pomodoroTimer = timer
    }

    /// Saves a finished block and starts its break, or starts the next block after a break.
    func advancePomodoro() {
        var event: PomodoroEvent?
        let settings = data.preferences.pomodoro
        let breakEnded = data.rest.map { settings.autoStartsNextBlock && $0.isOver(at: .now) } == true
        guard data.isBlockDue(at: .now) || breakEnded else { return }
        perform { event = $0.advancePomodoro() }
        guard let event else { return }
        switch event {
        case .blockCompleted: effects.play(.blockCompleted, preferences: data.preferences)
        case .blockStarted: effects.play(.blockStarted, preferences: data.preferences)
        }
    }

    func startNextBlock() { perform("Start Next Block") { $0.startNextBlock() } }

    /// Starts the next block from the break a notification offered it for, if that break is still on.
    func startNextBlock(afterRestStartedAt start: Date) {
        perform("Start Next Block") { $0.startNextBlock(afterRestStartedAt: start) }
    }

    func endRest() { perform("Skip Break") { $0.endRest() } }

    // MARK: - Achievements

    /// Records achievements the data has reached, announcing them. Measured off the main thread
    /// (it reads all of history) and once changes settle, so it never delays a tap.
    private func recordAchievements() {
        achievementTask?.cancel()
        let engine = self.engine
        achievementTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let earned = await Task.detached(priority: .utility) { engine.newlyEarnedAchievements(now: .now) }.value
            guard !Task.isCancelled, let self else { return }
            let fresh = earned.filter { self.data.achievements[$0.id] == nil }
            guard !fresh.isEmpty else { return }
            self.perform { data in
                for achievement in fresh where data.achievements[achievement.id] == nil {
                    data.achievements[achievement.id] = .now
                }
            }
            if fresh.count > 2 {
                self.show(Toast(kind: .achievements(fresh.count)))
            } else {
                fresh.forEach { self.show(Toast(kind: .achievement($0))) }
            }
            self.effects.play(.award, preferences: self.data.preferences)
        }
    }

    // MARK: - Toasts

    func show(_ toast: Toast) {
        if self.toast == nil && !isHandingOffToast {
            self.toast = toast
        } else {
            toastQueue.append(toast)
        }
    }

    /// Hides the banner, then shows the next one waiting.
    func dismissToast() {
        toast = nil
        guard !toastQueue.isEmpty else { return }
        // Until the next banner is up, new ones wait in line rather than take its place.
        isHandingOffToast = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            self.isHandingOffToast = false
            if !self.toastQueue.isEmpty { self.toast = self.toastQueue.removeFirst() }
        }
    }

    // MARK: - Coach

    /// Today's tips, minus those dismissed. Cached per data version and minute.
    var coachTips: [CoachTip] {
        let minute = Int(Date().timeIntervalSince1970 / 60)
        let key = "\(minute)-\(dismissedTips.count)"
        if let tipsCache, tipsCache.key == key { return tipsCache.tips }
        let tips = engine.coachTips(now: .now, limit: 8).filter { !dismissedTips.contains($0.id) }.prefix(4)
        tipsCache = (key, Array(tips))
        return Array(tips)
    }

    func dismiss(_ tip: CoachTip) {
        dismissedTips.insert(tip.id)
        tipsCache = nil
        Self.saveDismissedTips(dismissedTips, on: .now)
    }

    func run(_ tip: CoachTip) {
        guard let action = tip.action else { return }
        switch action {
        case .startFocus(let id):
            if let goal = goal(id), !engine.isRunning(goal) { toggleFocus(goal) }
        case .log(let id):
            if let goal = goal(id) { quickAdd(goal) }
        case .open(let id):
            select(id)
        case .setTarget(let id, let target):
            perform("Change Target") { data in data.updateGoal(id) { $0.target = target } }
            dismiss(tip)
        case .planDay:
            sheet = .plan(DayID(.now))
        case .reflect:
            sheet = .reflect(DayID(.now))
        }
    }

    private static func dismissedTipsKey(on date: Date) -> String {
        "dismissedTips-\(DayID(date))"
    }

    private static func loadDismissedTips(on date: Date) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: dismissedTipsKey(on: date)) ?? [])
    }

    private static func saveDismissedTips(_ tips: Set<String>, on date: Date) {
        let defaults = UserDefaults.standard
        // Only today's list is kept.
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("dismissedTips-") && key != dismissedTipsKey(on: date) {
            defaults.removeObject(forKey: key)
        }
        defaults.set(Array(tips), forKey: dismissedTipsKey(on: date))
    }

    // MARK: - Journal

    func updateJournal(_ day: DayID, _ name: String = "Edit Journal", _ change: (inout JournalEntry) -> Void) {
        perform(name) { $0.updateJournal(for: day, change) }
    }

    func togglePriority(_ goal: Goal, on day: DayID = DayID(.now)) {
        perform("Change Priorities") { $0.togglePriority(goal.id, on: day) }
    }

    private func registerUndo(_ patch: DataPatch, name: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                let result = store.persistence.update { patch.undo(on: &$0) }
                store.knownModification = result.modification
                store.apply(result.after, userInitiated: false)
                // Registering inside an undo makes it the redo.
                store.registerUndo(patch.reversed, name: name)
            }
        }
        undoManager.setActionName(name)
    }

    /// Celebrates goals this change completed. Both sides are judged on logged progress only: a
    /// running timer counts live, which would make a session's own goal look done already when it
    /// stops, and look newly done whenever anything else changes while it runs.
    private func celebrateNewCompletions(from previousData: AppData, to newData: AppData) {
        let moment = Date()
        var before = previousData
        before.session = nil
        var after = newData
        after.session = nil
        let previous = ProgressEngine(data: before)
        let current = ProgressEngine(data: after)
        announceWonChallenges(previous: previous, current: current, now: moment)
        for goal in current.activeGoals where current.isComplete(goal, now: moment) {
            guard let earlier = previous.goal(goal.id), !previous.isComplete(earlier, now: moment) else { continue }
            effects.play(.goalCompleted, preferences: data.preferences)
            if data.preferences.celebratesCompletion {
                let next = current.activeGoals.first { $0.stackAfter == goal.id && !current.isComplete($0, now: moment) && current.isScheduled($0, on: moment) }
                celebration = Celebration(goal: goal, next: next)
            }
            return
        }
    }

    /// A banner for a challenge this change finished without a miss.
    private func announceWonChallenges(previous: ProgressEngine, current: ProgressEngine, now: Date) {
        for goal in current.activeGoals where goal.challenge != nil {
            guard let status = current.challengeStatus(for: goal, now: now), status.isWon,
                  let earlier = previous.goal(goal.id), earlier.challenge == goal.challenge,
                  previous.challengeStatus(for: earlier, now: now)?.isWon == false else { continue }
            show(Toast(kind: .message(title: "\(status.challenge.title) complete",
                                      detail: "\(goal.name): every day, kept.", symbol: "trophy.fill")))
        }
    }

    // MARK: - Watching other processes

    private func watchForExternalChanges() {
        guard let directory = persistence.watchedDirectory else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            logger.error("Could not create \(directory.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return
        }
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else {
            logger.error("Could not watch \(directory.path, privacy: .public) for widget changes")
            return
        }
        // Saves are atomic renames, which register as writes to the folder rather than the file.
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    private func startDayTimer() {
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let current = Date()
                if !self.engine.calendar.isDate(current, inSameDayAs: self.currentDay) {
                    self.currentDay = self.engine.calendar.startOfDay(for: current)
                    self.now = current
                    self.dismissedTips = Self.loadDismissedTips(on: current)
                    self.tipsCache = nil
                    self.effects.dayDidChange(engine: self.engine)
                    self.persistence.backUpDaily()
                    // What's due today changed, though the data didn't.
                    self.onChange?(self.engine)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dayTimer = timer
    }
}

// MARK: - Actions

extension GoalStore {
    func goal(_ id: UUID) -> Goal? { engine.goal(id) }

    func select(_ goalID: UUID) { route = .goal(goalID) }

    func toggleFocus(_ goal: Goal) {
        let running = engine.isRunning(goal)
        perform(running ? "Stop Focus" : "Start Focus") { $0.toggleFocus(on: goal.id) }
    }

    func startFocus(_ goal: Goal, minutes: Int?) {
        perform("Start Focus") { $0.startFocus(on: goal.id, planned: minutes.map { Double($0) * 60 }) }
    }

    func stopFocus() { perform("Stop Focus") { $0.stopFocus() } }

    /// Stops the session a notification was about, if it's still the one there.
    func stopFocus(startedAt start: Date, on goalID: UUID) {
        perform("Stop Focus") { $0.stopFocus(startedAt: start, on: goalID) }
    }

    func rate(_ rating: SessionRating, as quality: FocusQuality) {
        perform("Rate Session") { $0.rateSession(rating.entryIDs, quality: quality) }
    }

    func rate(_ entry: LogEntry, as quality: FocusQuality?) {
        perform("Rate Session") { $0.rateSession([entry.id], quality: quality) }
    }

    /// Offers the rating question for a session this change ended, if it was long enough.
    private func askHowItWent(from before: AppData, to after: AppData) {
        guard after.preferences.asksSessionQuality, let ended = before.session,
              after.session.map({ !$0.isSameSession(as: ended) }) ?? true,
              after.entries.count > before.entries.count, let goal = after.goal(ended.goalID) else { return }
        let logged = after.entries.suffix(after.entries.count - before.entries.count)
            .filter { $0.source == .timer && $0.goalID == ended.goalID }
        let seconds = logged.reduce(0) { $0 + $1.amount }
        guard seconds >= SessionRating.minimumSeconds else { return }
        sessionRating = SessionRating(goal: goal, entryIDs: Set(logged.map(\.id)), seconds: seconds)
    }

    /// Starts a challenge today, or changes the length of the one running (keeping its start).
    func startChallenge(_ goal: Goal, days: Int, keepingStart: Bool = false) {
        let start = keepingStart ? goal.challenge?.start ?? DayID(.now) : DayID(.now)
        perform(goal.challenge == nil ? "Start Challenge" : "Change Challenge") {
            $0.startChallenge(on: goal.id, days: days, from: start)
        }
    }

    func restartChallenge(_ goal: Goal) {
        guard let days = goal.challenge?.days else { return }
        perform("Restart Challenge") { $0.startChallenge(on: goal.id, days: days, from: DayID(.now)) }
    }

    func endChallenge(_ goal: Goal) {
        perform("End Challenge") { $0.endChallenge(on: goal.id) }
    }

    /// Opens a time goal with its timer running: starts one unless it's already going.
    func focus(onGoal id: UUID) {
        guard let goal = goal(id), goal.kind == .time, !goal.isArchived else { return }
        if !engine.isRunning(goal) { toggleFocus(goal) }
        select(id)
    }

    func discardFocus() { perform("Discard Session") { $0.discardFocus() } }

    func togglePause() { perform { $0.togglePauseFocus() } }

    /// Adds five minutes to a planned session.
    func extendFocus(by minutes: Int = 5) {
        perform { data in
            guard let planned = data.session?.plannedDuration else { return }
            data.session?.plannedDuration = planned + Double(minutes * 60)
        }
    }

    /// Adds five minutes to the session a notification was about, if it's still the one there.
    func extendFocus(startedAt start: Date, on goalID: UUID, by minutes: Int = 5) {
        perform { $0.extendFocus(startedAt: start, on: goalID, by: minutes) }
    }

    func setSessionNote(_ note: String) { perform { $0.setSessionNote(note) } }

    func quickAdd(_ goal: Goal) { perform("Log Progress") { $0.quickAdd(to: goal.id) } }

    func log(_ amount: Double, for goal: Goal, at date: Date, note: String, duration: TimeInterval? = nil) {
        // On a goal that follows something (a book, a course, a video), its position moves too.
        perform("Log Progress") { $0.logReading(amount, for: goal.id, at: date, note: note, duration: duration) }
    }

    func deleteEntry(_ entry: LogEntry) { perform("Delete Entry") { $0.deleteEntry(entry.id) } }

    func updateEntry(_ entry: LogEntry) { perform("Edit Entry") { $0.updateEntry(entry) } }

    func save(_ goal: Goal) { perform("Edit Goal") { $0.upsert(goal) } }

    func delete(_ goal: Goal) {
        perform("Delete Goal") { $0.deleteGoal(goal.id) }
    }

    /// The active goals `goal` can go into: the same kind, and for amounts the same unit.
    func combineTargets(for goal: Goal) -> [Goal] {
        engine.activeGoals.filter { data.canCombine(goal.id, into: $0.id) }
    }

    /// Moves `source`'s history into `target` and removes it, as one undoable change. A page
    /// showing `source` moves to `target`.
    func combine(_ source: Goal, into target: Goal) {
        let showsSource = route == .goal(source.id)
        perform("Combine Goals") { $0.combineGoal(source.id, into: target.id) }
        if showsSource, goal(target.id) != nil { route = .goal(target.id) }
    }

    func duplicate(_ goal: Goal) {
        var copyID: UUID?
        perform("Duplicate Goal") { copyID = $0.duplicateGoal(goal.id)?.id }
        if let copyID { route = .goal(copyID) }
    }

    func archive(_ goal: Goal) { perform("Archive Goal") { $0.archiveGoal(goal.id) } }

    func unarchive(_ goal: Goal) { perform("Restore Goal") { $0.unarchiveGoal(goal.id) } }

    func startBreak(_ goal: Goal, until: Date?) { perform("Take a Break") { $0.startBreak(for: goal.id, until: until) } }

    func endBreak(_ goal: Goal) { perform("End Break") { $0.endBreak(for: goal.id) } }

    /// Reorders some of the goals (a sidebar section, the active ones) by a list move, keeping
    /// the rest where they are.
    func reorder(_ section: [Goal], from source: IndexSet, to destination: Int) {
        var reordered = section
        reordered.move(fromOffsets: source, toOffset: destination)
        let sectionIDs = Set(section.map(\.id))
        perform("Reorder Goals") { data in
            let slots = data.goals.indices.filter { sectionIDs.contains(data.goals[$0].id) }
            let byID = Dictionary(data.goals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (slot, goal) in zip(slots, reordered.compactMap { byID[$0.id] }) {
                data.goals[slot] = goal
            }
        }
    }

    func moveGoals(from source: IndexSet, to destination: Int) {
        perform("Reorder Goals") { $0.moveGoals(fromOffsets: source, toOffset: destination) }
    }

    func updatePreferences(_ change: (inout Preferences) -> Void) {
        perform { change(&$0.preferences) }
    }
}
