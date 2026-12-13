import MomentumCore
import SwiftUI

struct Sidebar: View {
    @Environment(GoalStore.self) private var store
    @State private var showsArchive = false
    /// Projects folded shut, their goals hidden.
    @State private var collapsed: Set<UUID> = []
    @State private var deletingGroup: MomentumCore.GoalGroup?

    var body: some View {
        @Bindable var store = store
        let engine = store.engine
        let summary = engine.todaySummary(now: store.now)
        List(selection: $store.route) {
            Section {
                Label("Today", systemImage: "sun.max")
                    .badge(summary.total - summary.done)
                    .tag(Route.today)
                Label("Notes", systemImage: "note.text")
                    .badge(store.data.activeNotes.count)
                    .tag(Route.notes)
                Label("Board", systemImage: "rectangle.split.3x1")
                    .tag(Route.board)
                Label("Journal", systemImage: "book.closed")
                    .tag(Route.journal)
                Label("Insights", systemImage: "chart.bar.xaxis")
                    .tag(Route.insights)
                Label("Awards", systemImage: "trophy")
                    .tag(Route.awards)
            }

            ForEach(sections) { section in
                Section {
                    ForEach(section.projects) { project in
                        DisclosureGroup(isExpanded: expanded(project.id)) {
                            ForEach(goals(in: project)) { goal in
                                goalRow(goal)
                            }
                        } label: {
                            ProjectRow(project: project)
                                .tag(Route.project(project.id))
                                .contextMenu { projectMenu(project) }
                        }
                    }
                    ForEach(section.goals) { goal in
                        goalRow(goal)
                    }
                    .onMove { source, destination in
                        store.reorder(section.goals, from: source, to: destination)
                    }
                } header: {
                    sectionHeader(section)
                }
            }

            if !engine.archivedGoals.isEmpty {
                Section(isExpanded: $showsArchive) {
                    ForEach(filter(engine.archivedGoals)) { goal in
                        SidebarGoalRow(goal: goal)
                            .tag(Route.goal(goal.id))
                            .opacity(0.6)
                            .contextMenu { GoalContextMenu(goal: goal) }
                    }
                } header: {
                    Text("Archived")
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $store.searchText, placement: .sidebar, prompt: "Search goals")
        .safeAreaInset(edge: .bottom) {
            if let session = store.data.session, let goal = store.goal(session.goalID) {
                MiniFocusPlayer(goal: goal, session: session)
                    .padding(10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.data.session?.goalID)
        .confirmationDialog("Delete \(deletingGroup?.name ?? "group")?",
                            isPresented: Binding(get: { deletingGroup != nil }, set: { if !$0 { deletingGroup = nil } }),
                            titleVisibility: .visible, presenting: deletingGroup) { group in
            Button("Delete Group", role: .destructive) { store.deleteGroup(group) }
        } message: { _ in
            Text("Its goals and projects stay, in no group.")
        }
    }

    /// One section of the sidebar: a group, or the goals and projects in none.
    private struct SidebarSection: Identifiable {
        var id: String
        var group: MomentumCore.GoalGroup?
        var title: String
        var projects: [Project]
        /// Goals straight in the group, in no project.
        var goals: [Goal]
    }

    /// The groups in their order, each with its projects and then its goals in no project; then
    /// whatever is in no group. Archived projects and goals stay out; a search keeps a project
    /// whose name or goals match.
    private var sections: [SidebarSection] {
        let data = store.data
        let active = filter(store.engine.activeGoals)
        let searching = !store.searchText.trimmingCharacters(in: .whitespaces).isEmpty
        func projects(in groupID: UUID?) -> [Project] {
            data.projects(inGroup: groupID).filter { project in
                !project.isArchived && (!searching || project.name.localizedCaseInsensitiveContains(store.searchText)
                    || active.contains { $0.projectID == project.id })
            }
        }
        func loose(in groupID: UUID?) -> [Goal] {
            active.filter { data.project(of: $0) == nil && data.groupID(of: $0) == groupID }
        }
        var result = data.allGroups().map { group in
            SidebarSection(id: group.id.uuidString, group: group, title: group.name,
                           projects: projects(in: group.id), goals: loose(in: group.id))
        }
        if searching { result.removeAll { $0.projects.isEmpty && $0.goals.isEmpty } }
        let ungrouped = SidebarSection(id: "none", group: nil, title: result.isEmpty ? "Goals" : "Other",
                                       projects: projects(in: nil), goals: loose(in: nil))
        if !ungrouped.projects.isEmpty || !ungrouped.goals.isEmpty { result.append(ungrouped) }
        return result
    }

    private func goals(in project: Project) -> [Goal] {
        filter(store.engine.activeGoals).filter { $0.projectID == project.id }
    }

    private func goalRow(_ goal: Goal) -> some View {
        SidebarGoalRow(goal: goal)
            .tag(Route.goal(goal.id))
            .contextMenu { GoalContextMenu(goal: goal) }
    }

    private func expanded(_ id: UUID) -> Binding<Bool> {
        Binding(get: { !collapsed.contains(id) }, set: { isOpen in
            if isOpen { collapsed.remove(id) } else { collapsed.insert(id) }
        })
    }

    @ViewBuilder
    private func sectionHeader(_ section: SidebarSection) -> some View {
        if let group = section.group {
            Label(group.name, systemImage: group.symbol)
                .contextMenu {
                    Button("Edit Group…", systemImage: "pencil") { store.sheet = .group(group) }
                    Button("New Project in Group…", systemImage: Project.defaultSymbol) { store.sheet = .project(nil, groupID: group.id) }
                    Divider()
                    Button("Archive Group", systemImage: "archivebox") { store.archiveGroup(group) }
                    Button("Delete Group…", systemImage: "trash", role: .destructive) { deletingGroup = group }
                }
        } else {
            Text(section.title)
        }
    }

    @ViewBuilder
    private func projectMenu(_ project: Project) -> some View {
        Button("Edit Project…", systemImage: "pencil") { store.sheet = .project(project, groupID: project.groupID) }
        Button("New Goal in Project…", systemImage: "plus") { store.newGoal(inProject: project.id) }
        Menu("Status") {
            ForEach(ProjectStatus.allCases) { status in
                Button(status.title) { store.setStatus(status, of: project) }
            }
        }
        Divider()
        Button("Archive Project", systemImage: "archivebox") { store.archiveProject(project) }
        Button("Delete Project", systemImage: "trash", role: .destructive) { store.deleteProject(project) }
    }

    private func filter(_ goals: [Goal]) -> [Goal] {
        let query = store.searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return goals }
        return goals.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.category.localizedCaseInsensitiveContains(query)
                || $0.books.contains { $0.title.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Reorders within one category section by rewriting those goals' slots in the full list.
}

private struct SidebarGoalRow: View {
    @Environment(GoalStore.self) private var store
    let goal: Goal

    var body: some View {
        let engine = store.engine
        HStack(spacing: 8) {
            GoalGlyph(goal: goal, size: 12)
                .frame(width: 20)
            Text(goal.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if engine.isRunning(goal) {
                Image(systemName: "waveform")
                    .foregroundStyle(.secondary)
                    .help("Focusing now")
            } else if goal.isOnBreak(at: store.now) {
                Image(systemName: "pause.circle")
                    .foregroundStyle(.secondary)
                    .help("On a break")
            }
            GoalRing(goal: goal, lineWidth: 2.5, showsIcon: false)
                .frame(width: 14, height: 14)
        }
    }
}

/// The running session, pinned to the bottom of the sidebar.
private struct MiniFocusPlayer: View {
    @Environment(GoalStore.self) private var store
    let goal: Goal
    let session: FocusSession

    var body: some View {
        HStack(spacing: 10) {
            GoalGlyph(goal: goal, size: 14)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(goal.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                SessionClockText(session: session)
                    .font(.callout.weight(.semibold))
            }
            Spacer(minLength: 0)
            Button {
                store.togglePause()
            } label: {
                Image(systemName: session.isRunning ? "pause.fill" : "play.fill")
            }
            .buttonStyle(CircleButtonStyle(tint: goal.tint, size: 26, prominent: false))
            .help(session.isRunning ? "Pause" : "Resume")
            Button {
                store.stopFocus()
            } label: {
                Image(systemName: "stop.fill")
            }
            .buttonStyle(CircleButtonStyle(tint: goal.tint, size: 26))
            .help("Stop and save")
        }
        .glassCard(tint: goal.tint, padding: 10, highlighted: true)
        .contentShape(Rectangle())
        .onTapGesture { store.select(goal.id) }
    }
}
