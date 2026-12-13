import MomentumCore
import SwiftUI

/// A group's or a project's symbol on a tile of its color.
struct OrganizationIcon: View {
    let symbol: String
    let color: GoalColor
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.tile, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The symbol, which opens the symbol picker.
private struct SymbolField: View {
    @Binding var symbol: String
    let color: GoalColor
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 10) {
                OrganizationIcon(symbol: symbol, color: color, size: 30)
                Text("Choose icon…")
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SymbolPicker(selection: $symbol, color: color) { isPresented = false }
        }
    }
}

/// Makes or edits a group: an area goals and projects sit under.
struct GroupEditor: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let group: GoalGroup?
    @State private var name: String
    @State private var symbol: String
    @State private var color: GoalColor
    @State private var details: String

    init(group: GoalGroup?) {
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _symbol = State(initialValue: group?.symbol ?? GoalGroup.defaultSymbol)
        _color = State(initialValue: group?.color ?? .gray)
        _details = State(initialValue: group?.details ?? "")
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(group == nil ? "New group" : "Edit group")
                .font(.title3.weight(.bold))
                .padding(20)
            Form {
                TextField("Name", text: $name, prompt: Text("e.g. Work, Health, Learning"))
                LabeledContent("Icon") { SymbolField(symbol: $symbol, color: color) }
                LabeledContent("Color") { ColorChooser(selection: $color) }
                TextField("What it's for", text: $details, prompt: Text("What it's for (optional)"), axis: .vertical)
                    .lineLimit(2...4)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(group == nil ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .primaryActionStyle(color.color)
                    .disabled(trimmedName.isEmpty)
            }
            .padding(16)
        }
        .sheetFrame(width: 460, height: 420)
        .background(Aurora())
    }

    private func save() {
        if let group {
            store.perform("Edit Group") { data in
                data.updateGroup(group.id) { edited in
                    edited.name = trimmedName
                    edited.symbol = symbol
                    edited.color = color
                    edited.details = details
                }
            }
        } else {
            store.perform("Add Group") { _ = $0.addGroup(name: trimmedName, symbol: symbol, color: color, details: details) }
        }
        dismiss()
    }
}

/// Makes or edits a project: its details, notes, group, status and dates.
struct ProjectEditor: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let project: Project?
    @State private var draft: Project
    @State private var hasStart: Bool
    @State private var hasDue: Bool

    init(project: Project?, groupID: UUID?) {
        self.project = project
        let draft = project ?? Project(name: "", groupID: groupID)
        _draft = State(initialValue: draft)
        _hasStart = State(initialValue: draft.startDate != nil)
        _hasDue = State(initialValue: draft.dueDate != nil)
    }

    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(project == nil ? "New project" : "Edit project")
                .font(.title3.weight(.bold))
                .padding(20)
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("e.g. Launch the app, Learn Rust"))
                    TextField("Outcome", text: $draft.details, prompt: Text("What finishing it looks like"), axis: .vertical)
                        .lineLimit(2...4)
                    LabeledContent("Icon") { SymbolField(symbol: $draft.symbol, color: draft.color) }
                    LabeledContent("Color") { ColorChooser(selection: $draft.color) }
                }
                Section {
                    Picker("Group", selection: $draft.groupID) {
                        Text("None").tag(UUID?.none)
                        ForEach(store.data.allGroups()) { group in
                            Text(group.name).tag(UUID?.some(group.id))
                        }
                    }
                    Picker("Status", selection: $draft.status) {
                        ForEach(ProjectStatus.allCases) { status in
                            Label(status.title, systemImage: status.symbolName).tag(status)
                        }
                    }
                    Toggle("Start date", isOn: $hasStart.animation())
                    if hasStart {
                        DatePicker("Starts", selection: date(\.startDate), displayedComponents: .date)
                    }
                    Toggle("Due date", isOn: $hasDue.animation())
                    if hasDue {
                        DatePicker("Due", selection: date(\.dueDate), displayedComponents: .date)
                    }
                }
                Section("Notes") {
                    TextField("Notes", text: $draft.notes, prompt: Text("Decisions, what's next, what's in the way"), axis: .vertical)
                        .lineLimit(3...8)
                        .labelsHidden()
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(project == nil ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .primaryActionStyle(draft.color.color)
                    .disabled(trimmedName.isEmpty)
            }
            .padding(16)
        }
        .sheetFrame(width: 500, height: 640)
        .background(Aurora(accent: draft.color.color))
    }

    /// A date that's there while its toggle is on: today until one is picked.
    private func date(_ keyPath: WritableKeyPath<Project, Date?>) -> Binding<Date> {
        Binding(get: { draft[keyPath: keyPath] ?? Self.suggestedDate(keyPath) },
                set: { draft[keyPath: keyPath] = $0 })
    }

    /// What a date shows when first turned on: a start of today, and a due date four weeks out,
    /// since a project is rarely due the day it gets one.
    private static func suggestedDate(_ keyPath: WritableKeyPath<Project, Date?>) -> Date {
        let today = Calendar.current.startOfDay(for: .now)
        guard keyPath == \Project.dueDate else { return today }
        return Calendar.current.date(byAdding: .day, value: 28, to: today) ?? today
    }

    private func save() {
        var edited = draft
        edited.name = trimmedName
        edited.startDate = hasStart ? (edited.startDate ?? Self.suggestedDate(\.startDate)) : nil
        edited.dueDate = hasDue ? (edited.dueDate ?? Self.suggestedDate(\.dueDate)) : nil
        if let project {
            // Only what this sheet edits: links and order may have changed since it opened.
            store.perform("Edit Project") { data in
                data.updateProject(project.id) { current in
                    current.name = edited.name
                    current.details = edited.details
                    current.notes = edited.notes
                    current.groupID = edited.groupID
                    current.symbol = edited.symbol
                    current.color = edited.color
                    current.status = edited.status
                    current.startDate = edited.startDate
                    current.dueDate = edited.dueDate
                }
            }
        } else {
            store.perform("Add Project") { data in
                _ = data.addProject(name: edited.name, details: edited.details, groupID: edited.groupID, symbol: edited.symbol,
                                    color: edited.color, status: edited.status, startDate: edited.startDate, dueDate: edited.dueDate)
                if !edited.notes.isEmpty, let made = data.projects.last { data.updateProject(made.id) { $0.notes = edited.notes } }
            }
        }
        dismiss()
    }
}
