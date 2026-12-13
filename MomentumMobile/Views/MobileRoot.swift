import MomentumCore
import SwiftUI

/// The iPhone and iPad app: a tab for each part, the Liquid Glass tab bar on iOS 26.
struct MobileRoot: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.undoManager) private var undoManager
    @State private var tab: MobileTab = .today
    @State private var todayPath: [UUID] = []
    @State private var boardPath: [BoardDestination] = []
    @State private var notesPath: [UUID] = []
    @State private var showsAwards = false

    // The body is split up so the compiler checks each part on its own: as one long chain it
    // gives up ("unable to type-check this expression in reasonable time") on Xcode 26.
    var body: some View {
        routing(presentations(tabs))
            .sessionRatingOverlay(store, bottomInset: 70)
            .appHaptics(store)
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            MobileTodayView(path: $todayPath)
                .tabItem { Label("Today", systemImage: "sun.max.fill") }
                .tag(MobileTab.today)
            NavigationStack(path: $notesPath) {
                NotesView { notesPath.append($0) }
                    .navigationDestination(for: UUID.self) { NoteEditor(noteID: $0) }
            }
            .tabItem { Label("Notes", systemImage: "note.text") }
            .tag(MobileTab.notes)
            NavigationStack(path: $boardPath) {
                BoardView { boardPath.append($0) }
                    .navigationDestination(for: BoardDestination.self) { destination in
                        BoardPage(destination: destination)
                    }
            }
            .tabItem { Label("Board", systemImage: "rectangle.split.3x1.fill") }
            .tag(MobileTab.board)
            NavigationStack { JournalView() }
                .tabItem { Label("Journal", systemImage: "book.closed.fill") }
                .tag(MobileTab.journal)
            // Awards sit inside Insights, so the tab bar keeps to five with Notes and the Board.
            NavigationStack {
                InsightsView()
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            // A filled, lit trophy ties the tab's badge to where the new awards are
                            // (a toolbar button draws only its symbol, so a dot can't go on it).
                            Button { showsAwards = true } label: {
                                Label("Awards", systemImage: newAwards > 0 ? "trophy.fill" : "trophy")
                            }
                            .tint(newAwards > 0 ? Color.attention : nil)
                            .accessibilityValue(newAwards > 0 ? "\(newAwards) new" : "")
                        }
                    }
                    .navigationDestination(isPresented: $showsAwards) { AwardsView() }
            }
            .tabItem { Label("Insights", systemImage: "chart.bar.xaxis") }
            .badge(newAwards)
            .tag(MobileTab.insights)
        }
        .sidebarOnWideScreens()
    }

    /// Sheets, the Focus cover, celebrations, toasts and the delete confirmation.
    private func presentations(_ content: some View) -> some View {
        let bindable = Bindable(store)
        return content
            .sheet(item: bindable.sheet) { route in
                MobileSheet(route: route)
                    .darkGround()
            }
            .fullScreenCover(isPresented: bindable.isFocusModePresented) {
                FocusModeView { store.isFocusModePresented = false }
                    .environment(store)
            }
            .overlay { celebrationOverlay }
            .overlay { toastOverlay }
            .confirmationDialog(deleteTitle, isPresented: isConfirmingDelete, titleVisibility: .visible,
                                presenting: store.confirmingDelete) { goal in
                Button("Delete Goal", role: .destructive) { store.delete(goal) }
                Button("Archive Instead") { store.archive(goal) }
            } message: { _ in
                Text("This removes the goal and all of its history. Archive it instead to keep its history.")
            }
            .combineGoalsConfirmation(store)
    }

    /// Keeps the selected tab, the Today path and the store's route in step both ways.
    private func routing(_ content: some View) -> some View {
        content
            .onAppear {
                store.undoManager = undoManager
                follow(store.route)
            }
            .onChange(of: undoManager) { _, manager in store.undoManager = manager }
            .onChange(of: store.route) { _, route in follow(route) }
            .onChange(of: tab) { _, tab in
                // Keep the store's idea of where we are in step, so routes set elsewhere still fire.
                store.route = route(for: tab)
            }
            .onChange(of: todayPath) { _, path in
                guard tab == .today else { return }
                store.route = path.last.map(Route.goal) ?? .today
            }
    }

    @ViewBuilder private var celebrationOverlay: some View {
        if let celebration = store.celebration {
            CelebrationOverlay(celebration: celebration) { store.celebration = nil }
                .id(celebration.id)
        }
    }

    @ViewBuilder private var toastOverlay: some View {
        if let toast = store.toast {
            ToastBanner(toast: toast)
                .id(toast.id)
        }
    }

    private var deleteTitle: String {
        "Delete \(store.confirmingDelete?.name ?? "goal")?"
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(get: { store.confirmingDelete != nil }, set: { if !$0 { store.confirmingDelete = nil } })
    }

    private func route(for tab: MobileTab) -> Route {
        guard tab == .today else { return tab.route }
        return todayPath.last.map(Route.goal) ?? .today
    }

    /// Awards earned in the last day, as a badge on the tab.
    private var newAwards: Int {
        let since = Date().addingTimeInterval(-86_400)
        return store.data.achievements.values.filter { $0 > since }.count
    }

    private func follow(_ route: Route?) {
        switch route {
        case .goal(let id):
            tab = .today
            if todayPath.last != id { todayPath = [id] }
        case .notes:
            tab = .notes
            // A note opened from elsewhere (Today's menu, a project) opens on top of the list.
            if let id = store.selectedNoteID, store.data.note(id) != nil {
                if notesPath.last != id { notesPath = [id] }
                store.selectedNoteID = nil
            }
        case .board: tab = .board
        case .journal: tab = .journal
        case .insights: tab = .insights
        case .awards:
            tab = .insights
            showsAwards = true
        case .project:
            // Projects open from Settings › Goals on iPhone.
            tab = .today
        case .today:
            tab = .today
            if !todayPath.isEmpty { todayPath = [] }
        case nil:
            break
        }
    }
}

enum MobileTab: Hashable {
    case today, notes, board, journal, insights

    var route: Route {
        switch self {
        case .today: .today
        case .notes: .notes
        case .board: .board
        case .journal: .journal
        case .insights: .insights
        }
    }
}

/// A page the board opens on iPhone, pushed in the board's own stack.
private struct BoardPage: View {
    @Environment(GoalStore.self) private var store
    let destination: BoardDestination

    var body: some View {
        switch destination {
        case .goal(let id):
            if let goal = store.goal(id) { GoalDetailView(goal: goal) }
        case .project(let id):
            if let project = store.data.project(id) { ProjectDetailView(project: project) }
        case .note(let id):
            NoteEditor(noteID: id)
        }
    }
}

/// The sheets the store asks for, presented the iPhone way.
struct MobileSheet: View {
    @Environment(GoalStore.self) private var store
    let route: SheetRoute

    var body: some View {
        Group {
            switch route {
            case .quickActions, .newGoal:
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
            case .group, .project:
                OrganizationSheet(route: route)
            }
        }
        .presentationDragIndicator(.visible)
    }
}

extension View {
    /// The tab bar becomes a sidebar on iPad (iOS 18 and later); a phone keeps the tab bar.
    @ViewBuilder
    func sidebarOnWideScreens() -> some View {
        if #available(iOS 18.0, *) {
            tabViewStyle(.sidebarAdaptable)
        } else {
            self
        }
    }
}
