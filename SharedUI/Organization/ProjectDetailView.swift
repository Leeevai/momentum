import MomentumCore
import SwiftUI

/// A project's page: what it's for, where it stands, its goals with their progress, its links
/// and notes.
struct ProjectDetailView: View {
    @Environment(GoalStore.self) private var store
    let project: Project
    @State private var confirmingDelete = false
    @State private var addingLink = false
    @State private var linkAddress = ""
    /// The editor or new goal it opens itself: on iPhone it can sit inside a sheet (Settings),
    /// where the store's sheet can't open.
    @State private var opened: SheetRoute?
    /// A note just started here, opened on iPhone.
    @State private var newNoteID: UUID?

    var body: some View {
        let progress = store.engine.progress(of: project, now: store.now)
        let goals = store.data.goals(inProject: project.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(progress)
                progressPane(progress, goals: goals)
                goalsPane(goals)
                if !project.details.isEmpty || !project.notes.isEmpty { aboutPane }
                notesPane
                linksPane
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Aurora(accent: project.color.color))
        .navigationTitle(project.name)
        #if os(macOS)
        .navigationSubtitle([project.groupID.flatMap { store.data.group($0)?.name }, project.status.title].compactMap { $0 }
            .joined(separator: " · "))
        #else
        // The header already names the project in large type; the bar keeps a small title, as
        // a goal's page does.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .confirmationDialog("Delete \(project.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Project", role: .destructive) { store.deleteProject(project) }
        } message: {
            Text("Its goals stay, with their history, in its group.")
        }
        .sheet(item: $opened) { route in
            OrganizationSheet(route: route)
                .darkGround()
        }
        .alert("Add a link", isPresented: $addingLink) {
            TextField("https://…", text: $linkAddress)
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
            Button("Add") { addLink() }
            Button("Cancel", role: .cancel) { linkAddress = "" }
        } message: {
            Text("A page for this project: a doc, a board, a repo.")
        }
    }

    // MARK: - Panes

    private func header(_ progress: ProgressEngine.ProjectProgress) -> some View {
        HStack(alignment: .center, spacing: 14) {
            OrganizationIcon(symbol: project.symbol, color: project.color, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { facts(progress) }
                    VStack(alignment: .leading, spacing: 2) { facts(progress) }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            statusMenu
        }
    }

    @ViewBuilder
    private func facts(_ progress: ProgressEngine.ProjectProgress) -> some View {
        if let group = project.groupID.flatMap(store.data.group) {
            Label { Text(group.name) } icon: { OrganizationIcon(symbol: group.symbol, color: group.color, size: 14) }
        }
        if let due = project.dueDate {
            Text(dueText(due, progress))
                .foregroundStyle(progress.isOverdue ? Color.attention : .secondary)
        }
        if let start = project.startDate {
            Text("Started \(start.formatted(date: .abbreviated, time: .omitted))")
        }
    }

    private func dueText(_ due: Date, _ progress: ProgressEngine.ProjectProgress) -> String {
        let date = due.formatted(date: .abbreviated, time: .omitted)
        guard project.status != .done, let days = progress.daysLeft else { return "Due \(date)" }
        switch days {
        case ..<0: return "Due \(date), \(-days) \(-days == 1 ? "day" : "days") late"
        case 0: return "Due today"
        case 1: return "Due tomorrow"
        default: return "Due \(date), \(days) days left"
        }
    }

    private var statusMenu: some View {
        Menu {
            ForEach(ProjectStatus.allCases) { status in
                Button {
                    store.setStatus(status, of: project)
                } label: {
                    Label(status.title, systemImage: status == project.status ? "checkmark" : status.symbolName)
                }
            }
        } label: {
            Label(project.status.title, systemImage: project.status.symbolName)
                .font(.callout.weight(.semibold))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .secondaryActionStyle(project.color.color, compact: true)
        .accessibilityLabel("Status: \(project.status.title)")
    }

    private func progressPane(_ progress: ProgressEngine.ProjectProgress, goals: [Goal]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Progress").paneTitleStyle()
                Spacer()
                Text(progress.fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressBar(progress: progress.fraction, color: project.color, height: 8)
            Text(progress.goalCount == 0
                 ? "No goals yet. Add the goals that get this done."
                 : "\(progress.goalsDone) of \(progress.goalCount) \(progress.goalCount == 1 ? "goal" : "goals") done for now")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .glassCard()
    }

    private func goalsPane(_ goals: [Goal]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Goals", trailing: AnyView(addGoalMenu))
            if goals.isEmpty {
                Text("Goals in this project show here, with how far each one is.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(goals) { goal in
                goalRow(goal)
                    .contextMenu {
                        Button("Remove from Project") { store.setProject(nil, for: goal) }
                    }
            }
        }
        .glassCard()
    }

    @ViewBuilder
    private func goalRow(_ goal: Goal) -> some View {
        let engine = store.engine
        let row = HStack(spacing: 12) {
            GoalIcon(goal: goal, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(goal.progressText(engine.currentAmount(for: goal, now: store.now), target: engine.target(for: goal)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            GoalRing(goal: goal, lineWidth: 3, showsIcon: false)
                .frame(width: 22, height: 22)
        }
        .contentShape(Rectangle())
        #if os(iOS)
        NavigationLink { MobileGoalPage(goal: goal) } label: { row }
            .buttonStyle(.plain)
        #else
        Button { store.select(goal.id) } label: { row }
            .buttonStyle(.plain)
        #endif
    }

    private var addGoalMenu: some View {
        let others = store.engine.activeGoals.filter { $0.projectID != project.id }
        return Menu {
            Button {
                store.newGoalProjectID = project.id
                opened = .newGoal
            } label: { Label("New Goal…", systemImage: "plus") }
            if !others.isEmpty {
                Divider()
                ForEach(others) { goal in
                    Button(goal.name) { store.setProject(project.id, for: goal) }
                }
            }
        } label: {
            Label("Add Goal", systemImage: "plus")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .secondaryActionStyle(project.color.color, compact: true)
    }

    private var aboutPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !project.details.isEmpty {
                Text("Outcome").paneTitleStyle()
                Text(project.details)
                    .textSelection(.enabled)
            }
            if !project.notes.isEmpty {
                Text("Notes").paneTitleStyle()
                    .padding(.top, project.details.isEmpty ? 0 : 4)
                Text(project.notes)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    /// The project's notes, newest first, and a button to start one in it.
    private var notesPane: some View {
        let notes = store.data.notes(inProject: project.id)
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Notes", trailing: AnyView(
                Button { openNewNote() } label: { Label("New Note", systemImage: "square.and.pencil") }
                    .secondaryActionStyle(project.color.color, compact: true)
            ))
            if notes.isEmpty {
                Text("Decisions, ideas and what's next, kept with the project.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(notes) { note in
                #if os(macOS)
                Button { store.showNote(note.id) } label: { NoteRow(note: note) }
                    .buttonStyle(.plain)
                #else
                NavigationLink { NoteEditor(noteID: note.id) } label: { NoteRow(note: note) }
                    .buttonStyle(.plain)
                #endif
            }
        }
        .glassCard()
        #if os(iOS)
        .navigationDestination(item: $newNoteID) { NoteEditor(noteID: $0) }
        #endif
    }

    private func openNewNote() {
        let id = store.newNote(projectID: project.id)
        #if os(macOS)
        store.showNote(id)
        #else
        newNoteID = id
        #endif
    }

    private var linksPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Links", trailing: AnyView(
                Button { addingLink = true } label: { Label("Add Link", systemImage: "plus") }
                    .secondaryActionStyle(project.color.color, compact: true)
            ))
            if project.links.isEmpty {
                Text("Docs, boards and repos for this project.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(project.links) { link in
                HStack {
                    Link(destination: link.url) {
                        Label(link.displayTitle, systemImage: "link")
                    }
                    Spacer()
                    Button {
                        store.perform("Remove Link") { data in
                            data.updateProject(project.id) { $0.links.removeAll { $0.id == link.id } }
                        }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove \(link.displayTitle)")
                }
            }
        }
        .glassCard()
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Menu {
                Button { opened = .project(project, groupID: project.groupID) } label: { Label("Edit Project…", systemImage: "pencil") }
                Button { store.archiveProject(project) } label: {
                    Label(project.isArchived ? "Restore" : "Archive", systemImage: "archivebox")
                }
                Divider()
                Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete Project…", systemImage: "trash") }
            } label: {
                Label("Project", systemImage: "ellipsis.circle")
            }
        }
    }

    private func addLink() {
        let text = linkAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        linkAddress = ""
        guard !text.isEmpty, let url = URL(string: text.contains("://") ? text : "https://\(text)") else { return }
        let link = GoalLink(title: url.host() ?? text, url: url)
        store.perform("Add Link") { data in
            data.updateProject(project.id) { $0.links.append(link) }
        }
    }
}

/// A project in a list: its icon, name and how far it is.
struct ProjectRow: View {
    @Environment(GoalStore.self) private var store
    let project: Project

    var body: some View {
        let progress = store.engine.progress(of: project, now: store.now)
        HStack(spacing: 8) {
            OrganizationIcon(symbol: project.symbol, color: project.color, size: 18)
            Text(project.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if project.status != .active {
                Badge(text: project.status.title, tint: project.status.badgeTint)
            }
            Text(progress.fraction.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .opacity(project.isArchived ? 0.6 : 1)
    }
}

/// The sheets the organization screens open themselves.
struct OrganizationSheet: View {
    let route: SheetRoute

    var body: some View {
        switch route {
        case .group(let group):
            GroupEditor(group: group)
        case .project(let project, let groupID):
            ProjectEditor(project: project, groupID: groupID)
        case .newGoal:
            NewGoalFlow()
        default:
            EmptyView()
        }
    }
}

extension ProjectStatus {
    /// A status badge's color: neutral while planning, the palette's attention color while
    /// paused, its success color once done. Active projects show no badge.
    var badgeTint: Color? {
        switch self {
        case .planning, .active: nil
        case .paused: .attention
        case .done: .success
        }
    }
}

extension AppData {
    /// Where a goal sits, as a breadcrumb: its group, then its project ("Learning › Rust
    /// Projects"); nil for a goal in neither.
    func breadcrumb(of goal: Goal) -> String? {
        let place = [groupID(of: goal).flatMap { group($0)?.name }, project(of: goal)?.name].compactMap { $0 }
        return place.isEmpty ? nil : place.joined(separator: " › ")
    }
}
