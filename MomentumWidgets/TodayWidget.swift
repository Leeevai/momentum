import MomentumCore
import SwiftUI
import WidgetKit

/// Every goal due today, each with its one-tap action.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .widgetBackground(for: entry)
                .widgetURL(DeepLink.today.url)
        }
        .configurationDisplayName("Today")
        .description("Today's goals and streaks, with one-click timers, check-ins and page logging.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> MomentumEntry {
        MomentumEntry(date: .now, engine: ProgressEngine(data: .demo()))
    }

    func getSnapshot(in context: Context, completion: @escaping (MomentumEntry) -> Void) {
        completion(WidgetTimeline.entry(preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MomentumEntry>) -> Void) {
        completion(WidgetTimeline.timeline())
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MomentumEntry

    var body: some View {
        if entry.engine.activeGoals.isEmpty {
            WidgetEmptyView()
        } else if family == .systemSmall {
            TodaySmall(entry: entry)
        } else {
            TodayList(entry: entry, maxRows: family == .systemLarge ? 4 : 3, isLarge: family == .systemLarge)
        }
    }
}

private struct TodaySmall: View {
    let entry: MomentumEntry

    var body: some View {
        let engine = entry.engine
        let summary = engine.todaySummary(now: entry.date)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Today").font(.headline)
                Spacer()
                StreakBadge(count: engine.longestCurrentStreak(now: entry.date))
            }
            Spacer(minLength: 4)
            if let session = entry.data.session, let goal = engine.goal(session.goalID) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(goal.name, systemImage: goal.symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    WidgetSessionClock(session: session, now: entry.date)
                        .font(.title.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 2)
                    HStack(spacing: 6) {
                        Button(intent: SetPausedIntent(goalID: goal.id, paused: session.isRunning)) {
                            Image(systemName: session.isRunning ? "pause.fill" : "play.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(goal.tint.opacity(0.18)))
                        }
                        WidgetWideButton(goal: goal, engine: engine)
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                }
            } else {
                let fraction = summary.total == 0 ? 0 : Double(summary.done) / Double(summary.total)
                HStack(alignment: .center, spacing: 10) {
                    ProgressRing(progress: fraction, color: .blue, lineWidth: 9) {
                        Text("\(summary.done)/\(summary.total)")
                            .font(.headline)
                            .monospacedDigit()
                    }
                    .frame(width: 78, height: 78)
                }
                Spacer(minLength: 4)
                Text(summary.total == 0 ? "Nothing due" : summary.done == summary.total ? "All done" : "\(summary.total - summary.done) to go")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct TodayList: View {
    let entry: MomentumEntry
    let maxRows: Int
    /// The large size: today's rings and numbers on top, the week at the bottom, and room for
    /// one or two goals to take a tile each.
    let isLarge: Bool

    var body: some View {
        let engine = entry.engine
        let goals = entry.filtered(engine.todayGoals(now: entry.date))
            .sorted { lhs, rhs in
                let left = engine.isRunning(lhs) ? 0 : (engine.isComplete(lhs, now: entry.date) ? 2 : 1)
                let right = engine.isRunning(rhs) ? 0 : (engine.isComplete(rhs, now: entry.date) ? 2 : 1)
                return left < right
            }
        // As much as the widget's height takes: the system sizes widgets differently on each Mac
        // and iPhone, and with larger text, and a layout taller than the widget is cut off at the
        // top and bottom. ViewThatFits shows the first candidate that fits.
        ViewThatFits(in: .vertical) {
            ForEach(candidates(goalCount: goals.count), id: \.self) { candidate in
                layout(goals, candidate)
            }
        }
    }

    /// One way to lay the widget out. Codable, because WidgetKit archives the views and needs
    /// every identity in them to be encodable.
    private struct Candidate: Hashable, Codable {
        var rows: Int
        var showsMore: Bool
        var showsWeek: Bool
    }

    /// Every layout worth trying, most informative first: each row count with "+N more" and then
    /// without (the header's "0 of 11 done" already says there are more), the large size giving
    /// up two rows before its week grid, and last the header alone, which fits at any text size.
    private func candidates(goalCount: Int) -> [Candidate] {
        var list: [Candidate] = []
        func add(_ rows: Int, week: Bool) {
            for more in [true, false] where !(more && goalCount <= rows) {
                let candidate = Candidate(rows: rows, showsMore: more, showsWeek: week)
                if !list.contains(candidate) { list.append(candidate) }
            }
        }
        if isLarge && goalCount <= 2 {
            // None, one or two goals, which take a tile each: all of them or none.
            add(goalCount, week: true)
            add(goalCount, week: false)
        } else {
            let most = max(1, min(maxRows, goalCount))
            if isLarge {
                for rows in stride(from: most, through: max(1, most - 2), by: -1) { add(rows, week: true) }
            }
            for rows in stride(from: most, through: 1, by: -1) { add(rows, week: false) }
        }
        add(0, week: false)
        return list
    }

    /// The header, up to `rows` goals, how many more there are, and on the large size the week.
    private func layout(_ goals: [Goal], _ candidate: Candidate) -> some View {
        let engine = entry.engine
        let summary = engine.todaySummary(now: entry.date)
        let shown = candidate.rows
        let showsMore = candidate.showsMore
        let showsWeek = candidate.showsWeek
        return VStack(alignment: .leading, spacing: isLarge ? 8 : 6) {
            if isLarge {
                TodayHero(entry: entry, goals: goals)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("Today").font(.headline)
                    Spacer()
                    Text("\(summary.done) of \(summary.total) done")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if goals.isEmpty {
                Text("Nothing due today. Enjoy it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if isLarge && goals.count <= 2 && shown > 0 {
                ForEach(goals) { goal in
                    TodayTile(goal: goal, entry: entry, showsDetail: goals.count == 1)
                }
            } else {
                ForEach(goals.prefix(shown)) { goal in
                    TodayRow(goal: goal, entry: entry, compact: !isLarge)
                }
            }
            if showsMore && goals.count > shown {
                Text("+\(goals.count - shown) more")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if showsWeek {
                WeekGrid(engine: engine, goals: Array(goals.prefix(4)), now: entry.date)
            }
        }
    }
}

private struct TodayRow: View {
    let goal: Goal
    let entry: MomentumEntry
    /// The medium size's rows: a little smaller, so three goals fit its height.
    var compact = false

    var body: some View {
        let engine = entry.engine
        let streak = engine.streak(for: goal, now: entry.date)
        HStack(spacing: 8) {
            Link(destination: DeepLink.goal(goal.id).url) {
                row(engine: engine, streak: streak)
            }
            WidgetActionButton(goal: goal, engine: engine, now: entry.date)
        }
    }

    private func row(engine: ProgressEngine, streak: ProgressEngine.Streak) -> some View {
        HStack(spacing: 10) {
            ProgressRing(progress: engine.ringProgress(for: goal, now: entry.date), color: goal.color, lineWidth: compact ? 3.5 : 4) {
                GoalGlyph(goal: goal, size: compact ? 10 : 11)
            }
            .frame(width: compact ? 28 : 32, height: compact ? 28 : 32)
            VStack(alignment: .leading, spacing: compact ? 0 : 1) {
                Text(goal.name)
                    .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                    .lineLimit(1)
                if let session = entry.data.session, session.goalID == goal.id {
                    WidgetSessionClock(session: session, now: entry.date)
                        .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(goal.tint)
                } else {
                    Text(goal.progressText(engine.currentAmount(for: goal, now: entry.date), target: engine.target(for: goal)))
                        .font(compact ? .caption2 : .caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            StreakBadge(count: streak.current, unit: streak.unit)
        }
    }
}

/// The large widget's top: today's goals as nested rings, beside the day's numbers.
private struct TodayHero: View {
    let entry: MomentumEntry
    let goals: [Goal]

    var body: some View {
        let engine = entry.engine
        let now = entry.date
        let summary = engine.todaySummary(now: now)
        let streak = engine.longestCurrentStreak(now: now)
        let focus = engine.data.goals.filter { $0.kind == .time }.reduce(0.0) { $0 + engine.amount(for: $1, on: now, now: now) }
        HStack(spacing: 14) {
            ZStack {
                ForEach(Array(goals.prefix(3).enumerated()), id: \.element.id) { index, goal in
                    ProgressRing(progress: engine.ringProgress(for: goal, now: now), color: goal.color, lineWidth: 7)
                        .padding(CGFloat(index) * 9)
                }
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text("Today")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(summary.total == 0 ? "Nothing due" : "\(summary.done) of \(summary.total) done")
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 10) {
                    if streak > 0 {
                        Label("\(streak)", systemImage: "flame.fill").foregroundStyle(.streak)
                    }
                    if focus > 0 {
                        Label(Formatting.duration(focus), systemImage: "timer").foregroundStyle(.secondary)
                    }
                }
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
    }
}

/// A goal with room to spare: glasscn's habit row, a glass tile with the ring, today's amount
/// or the running clock, a progress bar, the streak and the action.
private struct TodayTile: View {
    let goal: Goal
    let entry: MomentumEntry
    /// A lone goal also shows what the Goal widget does beyond its ring: a heatmap, the current
    /// book or the next milestones.
    var showsDetail = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let engine = entry.engine
        let progress = engine.progress(for: goal, now: entry.date)
        let streak = engine.streak(for: goal, now: entry.date)
        let dark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            row(engine: engine, progress: progress, streak: streak)
            if showsDetail {
                GoalDetailPanel(goal: goal, entry: entry, compact: false)
            }
        }
        .padding(12)
        // The widget's own tile, a wash on its ground: the apps' solid panes would read as
        // cards stacked on a card here.
        .background(shape.fill(dark ? Color.white.opacity(0.035) : Color.white.opacity(0.45)))
        .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06), lineWidth: 1))
    }

    private func row(engine: ProgressEngine, progress: Double, streak: ProgressEngine.Streak) -> some View {
        HStack(spacing: 12) {
            Link(destination: DeepLink.goal(goal.id).url) {
                HStack(spacing: 12) {
                    ProgressRing(progress: engine.ringProgress(for: goal, now: entry.date), color: goal.color, lineWidth: 5) {
                        GoalGlyph(goal: goal, size: 15)
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(goal.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            StreakBadge(count: streak.current, unit: streak.unit)
                        }
                        if let session = entry.data.session, session.goalID == goal.id {
                            WidgetSessionClock(session: session, now: entry.date)
                                .font(.title3.weight(.semibold))
                                .monospacedDigit()
                        } else {
                            Text(goal.progressText(engine.currentAmount(for: goal, now: entry.date), target: engine.target(for: goal)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        ProgressBar(progress: progress, color: goal.color, height: 5)
                    }
                }
            }
            WidgetActionButton(goal: goal, engine: engine, now: entry.date, size: 32)
        }
    }
}

/// This week at a glance: one dot per goal per day.
private struct WeekGrid: View {
    let engine: ProgressEngine
    let goals: [Goal]
    let now: Date

    var body: some View {
        let days = Heatmap.weeks(1, endingAt: now, engine: engine)[0]
        let symbols = engine.calendar.veryShortWeekdaySymbols
        let today = engine.startOfDay(now)
        VStack(alignment: .leading, spacing: 5) {
            Text("This week")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Grid(horizontalSpacing: 0, verticalSpacing: 5) {
                GridRow {
                    Color.clear.frame(width: 22, height: 1)
                    ForEach(days.indices, id: \.self) { index in
                        let weekday = (engine.calendar.firstWeekday - 1 + index) % 7 + 1
                        Text(symbols[weekday - 1])
                            .font(.caption2.weight(days[index] == today ? .bold : .regular))
                            .foregroundStyle(days[index] == today ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(goals) { goal in
                    GridRow {
                        GoalGlyph(goal: goal, size: 10)
                            .frame(width: 22, alignment: .leading)
                        ForEach(days.indices, id: \.self) { index in
                            dot(goal, days[index])
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dot(_ goal: Goal, _ day: Date?) -> some View {
        if let day {
            let intensity = engine.intensity(for: goal, on: day, now: now)
            if intensity >= 1 {
                Circle().fill(goal.color.swatch).frame(width: 11, height: 11)
            } else if intensity > 0 {
                Circle().fill(goal.tint.opacity(0.4)).frame(width: 11, height: 11)
            } else if engine.isRequired(goal, on: day) {
                Circle().strokeBorder(goal.tint.opacity(0.5), lineWidth: 1.5).frame(width: 11, height: 11)
            } else {
                Circle().fill(Color.primary.opacity(0.08)).frame(width: 5, height: 5)
            }
        } else {
            Circle().fill(Color.primary.opacity(0.08)).frame(width: 5, height: 5)
        }
    }
}
