import MomentumCore
import SwiftUI

/// Every goal, organized, from Settings: by group, each with its projects and then its goals in
/// no project. Drag to set the order Today and the widgets follow, archive what's on hold, and
/// bring archived goals back.
struct ManageGoalsView: View {
    @Environment(GoalStore.self) private var store
    @State private var deleting: Goal?
    @State private var deletingGroup: GoalGroup?
    /// Editors it opens itself: it sits inside the Settings sheet, where the store's sheet can't open.
    @State private var opened: SheetRoute?

    var body: some View {
        let engine = store.engine
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.projects) { project in
                        NavigationLink {
                            ProjectDetailView(project: project)
                        } label: {
                            ProjectRow(project: project)
                        }
                    }
                    ForEach(section.goals) { goal in
                        row(goal)
                            .swipeActions {
                                Button("Archive", systemImage: "archivebox") { store.archive(goal) }
                                    .tint(.attention)
                            }
                    }
                    .onMove { source, destination in
                        store.reorder(section.goals, from: source, to: destination)
                    }
                } header: {
                    header(section)
                }
            }
            if !engine.archivedGoals.isEmpty {
                Section {
                    ForEach(engine.archivedGoals) { goal in
                        HStack {
                            row(goal)
                                .opacity(0.6)
                            Button("Restore") { store.unarchive(goal) }
                                .buttonStyle(.borderless)
                                .font(.callout.weight(.semibold))
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = goal }
                                .tint(.red)
                        }
                    }
                } header: {
                    Text("Archived")
                } footer: {
                    Text("Archived goals keep their history. Restore one to bring it back to Today.")
                }
            }
        }
        .navigationTitle("Goals")
        // Pushed inside Settings, it brings its own black: the sheet's doesn't reach a pushed list.
        .darkGround()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { opened = .project(nil, groupID: nil) } label: { Label("New Project", systemImage: Project.defaultSymbol) }
                    Button { opened = .group(nil) } label: { Label("New Group", systemImage: GoalGroup.defaultSymbol) }
                } label: {
                    Label("New", systemImage: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(item: $opened) { route in
            OrganizationSheet(route: route)
                .darkGround()
        }
        .confirmationDialog(
            "Delete \(deleting?.name ?? "goal")?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { goal in
            Button("Delete Goal", role: .destructive) { store.delete(goal) }
        } message: { _ in
            Text("This removes the goal and all of its history.")
        }
        .confirmationDialog(
            "Delete \(deletingGroup?.name ?? "group")?",
            isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }),
            titleVisibility: .visible,
            presenting: deletingGroup
        ) { group in
            Button("Delete Group", role: .destructive) { store.deleteGroup(group) }
        } message: { _ in
            Text("Its goals and projects stay, in no group.")
        }
    }

    /// One section: a group, or the goals and projects in none.
    private struct ListSection: Identifiable {
        var id: String
        var group: GoalGroup?
        var title: String
        var projects: [Project]
        var goals: [Goal]
    }

    private var sections: [ListSection] {
        let data = store.data
        let active = store.engine.activeGoals
        func loose(in groupID: UUID?) -> [Goal] {
            active.filter { data.project(of: $0) == nil && data.groupID(of: $0) == groupID }
        }
        var result = data.allGroups().map { group in
            ListSection(id: group.id.uuidString, group: group, title: group.name,
                        projects: data.projects(inGroup: group.id).filter { !$0.isArchived }, goals: loose(in: group.id))
        }
        let ungrouped = ListSection(id: "none", group: nil, title: result.isEmpty ? "Goals" : "Other",
                                    projects: data.projects(inGroup: nil).filter { !$0.isArchived }, goals: loose(in: nil))
        if !ungrouped.projects.isEmpty || !ungrouped.goals.isEmpty { result.append(ungrouped) }
        return result
    }

    @ViewBuilder
    private func header(_ section: ListSection) -> some View {
        if let group = section.group {
            HStack {
                // The group's own icon and color, as on the Mac sidebar and the board.
                Label { Text(group.name) } icon: { OrganizationIcon(symbol: group.symbol, color: group.color, size: 16) }
                Spacer()
                Menu {
                    Button("Edit Group", systemImage: "pencil") { opened = .group(group) }
                    Button("New Project in Group", systemImage: Project.defaultSymbol) { opened = .project(nil, groupID: group.id) }
                    Divider()
                    Button("Delete Group", systemImage: "trash", role: .destructive) { deletingGroup = group }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("\(group.name) actions")
                }
            }
        } else {
            Text(section.title)
        }
    }

    private func row(_ goal: Goal) -> some View {
        HStack(spacing: 12) {
            GoalIcon(goal: goal, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.name)
                    .font(.body.weight(.medium))
                Text(goal.targetDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
