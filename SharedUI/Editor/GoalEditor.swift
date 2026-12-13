import MomentumCore
import SwiftUI

struct GoalEditor: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    var onBack: (() -> Void)?
    @State private var draft: Goal
    @State private var hasReminder: Bool
    @State private var reminderTime: Date
    @State private var reminderRepeat: Int?
    @State private var reminderUntil: Date
    @State private var hasDeadline: Bool
    /// Where the goal goes: a project, else straight in a group (nil: none). Read from the data
    /// when the sheet appears, since a goal in a category is in its category's group.
    @State private var projectID: UUID?
    @State private var groupID: UUID?
    @State private var placed = false

    init(goal: Goal, isNew: Bool, onBack: (() -> Void)? = nil) {
        self.isNew = isNew
        self.onBack = onBack
        _draft = State(initialValue: goal)
        _hasReminder = State(initialValue: goal.reminder?.isEnabled ?? false)
        let reminder = goal.reminder ?? ReminderSchedule()
        _reminderTime = State(initialValue: Calendar.current.date(bySettingHour: reminder.hour, minute: reminder.minute, second: 0, of: .now) ?? .now)
        _reminderRepeat = State(initialValue: reminder.repeatMinutes)
        _reminderUntil = State(initialValue: Calendar.current.date(bySettingHour: reminder.repeatUntilMinute / 60, minute: reminder.repeatUntilMinute % 60, second: 0, of: .now) ?? .now)
        _hasDeadline = State(initialValue: goal.deadline != nil)
    }

    /// The tracking kind is fixed once a goal has history, since amounts are stored in its units,
    /// and while its timer runs, since a session's seconds only mean something to a time goal.
    private var kindIsLocked: Bool {
        !isNew && (store.data.entries.contains { $0.goalID == draft.id } || store.data.session?.goalID == draft.id)
    }

    private var isValid: Bool {
        let named = !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let targeted = draft.kind == .milestones || draft.target > 0
        let scheduled = draft.effectivePeriod != .daily || !draft.weekdays.isEmpty
        return named && targeted && scheduled
    }

    var body: some View {
        VStack(spacing: 0) {
            preview
            Form {
                basics
                tracking
                schedule
                extras
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            footer
        }
        .sheetFrame(width: 580, height: 720)
        .background(Aurora(accent: draft.tint))
        .onChange(of: draft.kind) { old, kind in
            guard isNew, old != kind else { return }
            applyDefaults(for: kind)
        }
        .onAppear(perform: place)
    }

    // MARK: - Sections

    private var preview: some View {
        HStack(spacing: 14) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(CircleButtonStyle(tint: .secondary, size: 28, prominent: false))
                .help("Back to templates")
            }
            GoalIcon(goal: draft, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.name.isEmpty ? "New goal" : draft.name)
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                Text("\(draft.targetDescription) · \(draft.scheduleDescription())")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.interpolate)
            }
            Spacer()
        }
        .padding(20)
        .animation(.snappy, value: draft)
    }

    private var basics: some View {
        Section {
            TextField("Name", text: $draft.name, prompt: Text("e.g. Deep work, Read, Gym"))
            LabeledContent("Icon") {
                SymbolPickerButton(goal: $draft)
            }
            LabeledContent("Color") {
                ColorChooser(selection: $draft.color)
            }
            Picker("Project", selection: $projectID) {
                Text("None").tag(UUID?.none)
                ForEach(store.data.projects.filter { !$0.isArchived || $0.id == projectID }) { project in
                    Text(project.name).tag(UUID?.some(project.id))
                }
            }
            if let project = projectID.flatMap(store.data.project) {
                LabeledContent("Group", value: project.groupID.flatMap(store.data.group)?.name ?? "None")
            } else {
                Picker("Group", selection: $groupID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.data.allGroups()) { group in
                        Text(group.name).tag(UUID?.some(group.id))
                    }
                }
            }
            TextField("Why it matters", text: $draft.details, prompt: Text("Optional: a note to your future self"), axis: .vertical)
                .lineLimit(2...4)
        }
    }

    private var tracking: some View {
        Section {
            Picker("Track", selection: $draft.kind) {
                ForEach(GoalKind.allCases) { kind in
                    Label(kind.title, systemImage: kind.symbolName).tag(kind)
                }
            }
            .disabled(kindIsLocked)
            Text(kindIsLocked ? "The tracking type can't change once a goal has history or a running timer." : draft.kind.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            if draft.kind == .count || draft.kind == .amount {
                TextField("Unit", text: $draft.unit, prompt: Text(draft.kind == .count ? "workouts, glasses…" : "pages, km, words, $…"))
            }
            if draft.kind.usesPeriod {
                Picker("Period", selection: $draft.period) {
                    ForEach(GoalPeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TargetField(goal: $draft)
                if draft.kind != .books && draft.period != .total {
                    StreakMinimumField(goal: $draft)
                }
            }
        } header: {
            Text("Tracking")
        }
    }

    private var offersChallenge: Bool {
        draft.supportsChallenge || draft.challenge != nil
    }

    private var challengeLength: Binding<Int?> {
        Binding(
            get: { draft.challenge?.days },
            set: { days in
                draft.challenge = days.map { Challenge(start: draft.challenge?.start ?? DayID(.now), days: $0) }
            }
        )
    }

    /// The lengths on offer: those that leave days to go (and the current one, so the picker
    /// can show it).
    private var challengeLengths: [Int] {
        guard let challenge = draft.challenge else { return Challenge.lengths }
        let elapsed = store.engine.challengeStatus(for: draft, now: store.now)?.dayNumber ?? 0
        return Challenge.lengths.filter { $0 > elapsed || $0 == challenge.days }
    }

    private var challengeCaption: String {
        guard let challenge = draft.challenge else {
            return "Commit to a run of days. Every day it's due counts, and an award waits at the end."
        }
        if challenge.start == DayID(.now) { return "Starts today. Days off and breaks don't count against it." }
        let started = challenge.start.date().formatted(.dateTime.month(.abbreviated).day())
        return "Started \(started). To start over, use the goal's page."
    }

    @ViewBuilder
    private var schedule: some View {
        if draft.kind.usesPeriod && draft.period == .daily {
            Section("Days") {
                WeekdayChooser(selection: $draft.weekdays, tint: draft.tint)
                Text("Days off never break your streak.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if offersChallenge {
            Section("Challenge") {
                Picker("Challenge", selection: challengeLength.animation()) {
                    Text("None").tag(Int?.none)
                    ForEach(challengeLengths, id: \.self) { Text("\($0) days").tag(Int?.some($0)) }
                }
                Text(challengeCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if draft.kind.usesPeriod && draft.period == .total {
            Section("Deadline") {
                Toggle("Finish by a date", isOn: $hasDeadline.animation())
                    .onChange(of: hasDeadline) { _, on in
                        // The picker only shows a default; store it, or the goal saves without one.
                        if on && draft.deadline == nil {
                            draft.deadline = Calendar.current.date(byAdding: .month, value: 3, to: .now)
                        }
                    }
                if hasDeadline {
                    DatePicker("Deadline", selection: Binding(
                        get: { draft.deadline ?? Calendar.current.date(byAdding: .month, value: 3, to: .now) ?? .now },
                        set: { draft.deadline = $0 }
                    ), in: Date.now..., displayedComponents: .date)
                }
            }
        }
    }

    private var extras: some View {
        Section("Extras") {
            if draft.kind == .time {
                Picker("Focus sessions", selection: $draft.focusMinutes) {
                    Text("Open-ended").tag(Int?.none)
                    ForEach(FocusLengthMenu.lengths, id: \.self) { Text("\($0) minutes").tag(Int?.some($0)) }
                }
            }
            if draft.kind != .milestones {
                QuickStepField(goal: $draft)
            }
            let anchors = store.engine.possibleAnchors(for: draft)
            if !anchors.isEmpty {
                Picker(selection: $draft.stackAfter) {
                    Text("Nothing").tag(UUID?.none)
                    ForEach(anchors) { goal in
                        Label(goal.name, systemImage: goal.symbol).tag(UUID?.some(goal.id))
                    }
                } label: {
                    Text("Do it right after")
                    Text("Habit stacking: Today lists it after that goal, and finishing that goal suggests this one.")
                }
            }
            Toggle("Daily reminder", isOn: $hasReminder.animation())
            if hasReminder {
                DatePicker(reminderRepeat == nil ? "Remind me at" : "First reminder", selection: $reminderTime, displayedComponents: .hourAndMinute)
                Picker("Repeat", selection: $reminderRepeat.animation()) {
                    Text("Once a day").tag(Int?.none)
                    Text("Every hour").tag(Int?.some(60))
                    Text("Every 2 hours").tag(Int?.some(120))
                    Text("Every 3 hours").tag(Int?.some(180))
                }
                if reminderRepeat != nil {
                    DatePicker("Until", selection: $reminderUntil, displayedComponents: .hourAndMinute)
                }
                Text("Skipped automatically once the goal is done.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            if !isNew {
                Text("Links, milestones and books are edited on the goal's page.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(isNew ? "Add Goal" : "Save") { save() }
                .keyboardShortcut(.defaultAction)
                .primaryActionStyle(draft.tint)
                .disabled(!isValid)
        }
        .padding(16)
        .background(.bar)
    }

    // MARK: - Behavior

    /// Reads where the goal is, once: a new goal started from a project's page goes into it.
    private func place() {
        guard !placed else { return }
        placed = true
        if isNew, let pending = store.newGoalProjectID {
            projectID = pending
            store.newGoalProjectID = nil
        } else {
            projectID = draft.projectID.flatMap(store.data.project)?.id
        }
        groupID = store.data.groupID(of: draft)
    }

    private func applyDefaults(for kind: GoalKind) {
        draft.quickAddStep = kind.defaultStep
        switch kind {
        case .time: draft.target = 30 * 60; draft.unit = ""
        case .count: draft.target = 1; if draft.unit.isEmpty { draft.unit = "times" }
        case .amount: draft.target = 10
        case .books: draft.target = 12; draft.period = .yearly; draft.unit = ""
        case .milestones: draft.target = 0
        }
    }

    private func save() {
        var goal = draft
        goal.name = goal.name.trimmingCharacters(in: .whitespacesAndNewlines)
        goal.unit = goal.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasDeadline || goal.period != .total { goal.deadline = nil }
        if hasReminder {
            let calendar = Calendar.current
            let parts = calendar.dateComponents([.hour, .minute], from: reminderTime)
            let until = calendar.dateComponents([.hour, .minute], from: reminderUntil)
            goal.reminder = ReminderSchedule(
                isEnabled: true,
                hour: parts.hour ?? 18,
                minute: parts.minute ?? 0,
                repeatMinutes: reminderRepeat,
                repeatUntilMinute: (until.hour ?? 20) * 60 + (until.minute ?? 0)
            )
        } else {
            goal.reminder = nil
        }
        store.perform(isNew ? "Add Goal" : "Edit Goal") { data in
            if isNew {
                data.upsert(goal)
            } else {
                // Only the settings this sheet edits: milestones, books, links and breaks may have
                // changed (from a widget, the menu bar) since it opened.
                data.updateGoal(goal.id) { $0.applySettings(from: goal) }
            }
            // Its place, through the operations that keep its category the group's name.
            if let projectID {
                data.setProject(projectID, forGoal: goal.id)
            } else if data.project(of: goal) != nil || groupID != data.groupID(of: goal) || isNew {
                data.setGroup(groupID, forGoal: goal.id)
            }
        }
        if isNew { store.select(goal.id) }
        dismiss()
    }
}

/// The per-period target, in hours and minutes for time goals.
private struct TargetField: View {
    @Binding var goal: Goal

    var body: some View {
        if goal.kind == .time {
            LabeledContent("Target") {
                HStack(spacing: 6) {
                    Stepper(value: hours, in: 0...999) {
                        Text("\(hours.wrappedValue) h").monospacedDigit()
                    }
                    Stepper(value: minutes, in: 0...55, step: 5) {
                        Text("\(minutes.wrappedValue) m").monospacedDigit()
                    }
                    Text("a \(goal.period == .total ? "total" : goal.period.noun)")
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            LabeledContent("Target") {
                HStack(spacing: 6) {
                    TextField("Target", value: $goal.target, format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Stepper("", value: $goal.target, in: 0...1_000_000, step: 1)
                        .labelsHidden()
                    Text("\(goal.displayUnit) \(goal.period == .total ? "in total" : "a \(goal.period.noun)")")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var hours: Binding<Int> {
        Binding(
            get: { Int(goal.target) / 3600 },
            set: { goal.target = Double($0 * 3600 + (Int(goal.target) % 3600)) }
        )
    }

    private var minutes: Binding<Int> {
        Binding(
            get: { (Int(goal.target) % 3600) / 60 },
            set: { goal.target = Double((Int(goal.target) / 3600) * 3600 + $0 * 60) }
        )
    }
}

/// The "two-minute rule": a smaller amount that still keeps the streak on a hard day.
private struct StreakMinimumField: View {
    @Binding var goal: Goal

    var body: some View {
        Toggle(isOn: Binding(
            get: { goal.streakMinimum != nil },
            set: { goal.streakMinimum = $0 ? defaultMinimum : nil }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Keep the streak with less on hard days")
                Text("The ring still shows the full target.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        if let minimum = goal.streakMinimum {
            if goal.kind == .time {
                Stepper(value: Binding(get: { Int(minimum / 60) }, set: { goal.streakMinimum = Double(max(1, $0) * 60) }),
                        in: 1...max(1, Int(goal.target / 60)), step: 5) {
                    LabeledContent("At least", value: Formatting.duration(minimum))
                }
            } else {
                LabeledContent("At least") {
                    HStack {
                        TextField("Minimum", value: Binding(get: { minimum }, set: { goal.streakMinimum = max(0.01, $0) }),
                                  format: .number.precision(.fractionLength(0...2)))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text(goal.displayUnit).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// A fifth of the target, rounded to something sensible.
    private var defaultMinimum: Double {
        goal.kind == .time ? max(5, (goal.target / 60 / 5 / 5).rounded() * 5) * 60 : max(1, (goal.target / 5).rounded())
    }
}

/// The quick-add increment: minutes for time goals, pages per tap for books.
private struct QuickStepField: View {
    @Binding var goal: Goal

    var body: some View {
        switch goal.kind {
        case .time:
            Stepper(value: Binding(get: { Int(goal.quickAddStep / 60) }, set: { goal.quickAddStep = Double($0 * 60) }), in: 1...240, step: 5) {
                LabeledContent("Quick add", value: Formatting.duration(goal.quickAddStep))
            }
        case .books:
            Stepper(value: Binding(get: { Int(goal.quickAddStep) }, set: { goal.quickAddStep = Double($0) }), in: 1...200, step: 5) {
                LabeledContent("Pages per tap", value: "\(Int(goal.quickAddStep))")
            }
        case .count, .amount:
            LabeledContent("Quick add") {
                HStack {
                    TextField("Step", value: $goal.quickAddStep, format: .number.precision(.fractionLength(0...2)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text(goal.displayUnit).foregroundStyle(.secondary)
                }
            }
        case .milestones:
            EmptyView()
        }
    }
}

/// The palette's goal colors, wrapping onto a second line at phone width. Each is named for
/// VoiceOver as it looks in the palette.
struct ColorChooser: View {
    @Binding var selection: GoalColor
    @Environment(\.palette) private var palette

    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(GoalColor.allCases) { option in
                let isSelected = selection == option
                let name = palette.light.swatch(option).name
                Button {
                    withAnimation(.snappy) { selection = option }
                } label: {
                    Circle()
                        .fill(palette.color(option))
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(isSelected ? 0.9 : 0), lineWidth: 2).padding(-3))
                        .scaleEffect(isSelected ? 1.1 : 1)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
    }
}

struct WeekdayChooser: View {
    @Binding var selection: Set<Int>
    var tint: Color = .accent
    @Environment(\.self) private var environment

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.shortWeekdaySymbols
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(order, id: \.self) { day in
                    let isOn = selection.contains(day)
                    Button {
                        withAnimation(.snappy) {
                            if isOn { selection.remove(day) } else { selection.insert(day) }
                        }
                    } label: {
                        Text(symbols[day - 1])
                            .font(.caption.weight(.semibold))
                            .frame(width: 44, height: 28)
                            .background(Capsule().fill(isOn ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.07))))
                            .foregroundStyle(isOn ? tint.foreground(in: environment) : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Button("Every day") { selection = Set(1...7) }
                Button("Weekdays") { selection = Set(2...6) }
                Button("Weekends") { selection = [1, 7] }
            }
            .controlSize(.small)
        }
    }
}
