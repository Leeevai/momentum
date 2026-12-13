import MomentumCore
import SwiftUI

struct RootView: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            Sidebar()
                .darkGround()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            detail
                .frame(minWidth: 560)
                .softScrollEdge(when: colorScheme == .dark)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { store.sheet = .newGoal } label: { Label("New Goal", systemImage: "target") }
                    Button { store.sheet = .project(nil, groupID: nil) } label: { Label("New Project…", systemImage: Project.defaultSymbol) }
                    Button { store.sheet = .group(nil) } label: { Label("New Group…", systemImage: GoalGroup.defaultSymbol) }
                } label: {
                    Label("New Goal", systemImage: "plus")
                } primaryAction: {
                    store.sheet = .newGoal
                }
                .help("New goal (⌘N); hold for a project or a group")
            }
        }
        .darkWindowChrome()
        .sheet(item: $store.sheet) { route in
            SheetContent(route: route)
                .darkGround()
        }
        .overlay {
            if let celebration = store.celebration {
                CelebrationOverlay(celebration: celebration) { store.celebration = nil }
                    .id(celebration.id)
            }
        }
        .overlay {
            if store.isFocusModePresented {
                FocusModeView { withAnimation(.easeInOut(duration: 0.35)) { store.isFocusModePresented = false } }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: store.isFocusModePresented)
        .overlay {
            if let toast = store.toast {
                ToastBanner(toast: toast)
                    .id(toast.id)
            }
        }
        .sessionRatingOverlay(store, bottomInset: 20)
        .confirmationDialog(
            "Delete \(store.confirmingDelete?.name ?? "goal")?",
            isPresented: Binding(get: { store.confirmingDelete != nil }, set: { if !$0 { store.confirmingDelete = nil } }),
            presenting: store.confirmingDelete
        ) { goal in
            Button("Delete Goal", role: .destructive) { store.delete(goal) }
            Button("Archive Instead") { store.archive(goal) }
        } message: { _ in
            Text("This removes the goal and all of its history. You can undo it with ⌘Z, or archive the goal to keep its history.")
        }
        .combineGoalsConfirmation(store)
        .onAppear { store.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in store.undoManager = manager }
    }

    @ViewBuilder
    private var detail: some View {
        switch store.route {
        case .goal(let id):
            if let goal = store.goal(id) {
                GoalDetailView(goal: goal)
                    .id(id)
            } else {
                TodayView()
            }
        case .project(let id):
            if let project = store.data.project(id) {
                ProjectDetailView(project: project)
                    .id(id)
            } else {
                TodayView()
            }
        case .board:
            BoardView { destination in
                switch destination {
                case .goal(let id): store.route = .goal(id)
                case .project(let id): store.route = .project(id)
                case .note(let id): store.showNote(id)
                }
            }
        case .notes:
            NotesView()
        case .insights:
            InsightsView()
        case .journal:
            JournalView()
        case .awards:
            AwardsView()
        case .today, nil:
            TodayView()
        }
    }
}

private struct SheetContent: View {
    @Environment(GoalStore.self) private var store
    let route: SheetRoute

    var body: some View {
        switch route {
        case .quickActions:
            QuickActionsView()
        case .newGoal:
            NewGoalFlow()
        case .importTodos(let link):
            ImportTodosSheet(initialLink: link)
        case .editGoal(let goal):
            GoalEditor(goal: goal, isNew: false)
        case .log(let goalID, let entry, let day):
            if let goal = store.goal(goalID) { LogProgressSheet(goal: goal, entry: entry, day: day) }
        case .link(let goalID, let link):
            LinkEditor(goalID: goalID, link: link)
        case .book(let goalID, let book):
            BookEditor(goalID: goalID, book: book, follows: store.goal(goalID)?.follows ?? .book)
        case .share(let goal):
            ShareCardSheet(goal: goal)
        case .plan(let day):
            PlanSheet(day: day)
        case .reflect(let day):
            ReflectSheet(day: day)
        case .review:
            WeekReviewSheet()
        case .group(let group):
            GroupEditor(group: group)
        case .project(let project, let groupID):
            ProjectEditor(project: project, groupID: groupID)
        }
    }
}
