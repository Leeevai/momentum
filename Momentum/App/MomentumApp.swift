import AppKit
import MomentumCore
import SwiftUI

@main
struct MomentumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = GoalStore()

    var body: some Scene {
        Window("Momentum", id: "main") {
            RootView()
                .storePalette()
                .environment(store)
                .frame(minWidth: 880, minHeight: 600)
                .onOpenURL { url in DeepLink(url: url).map(handle) }
        }
        .defaultSize(width: 1180, height: 800)
        .windowToolbarStyle(.unified)
        .commands { MomentumCommands(store: store) }

        Settings {
            SettingsView()
                .storePalette()
                .environment(store)
                .darkGround()
                .darkWindowChrome()
        }

        MenuBarExtra {
            MenuBarPanel()
                .storePalette()
                .environment(store)
                .darkGround()
        } label: {
            MenuBarLabel()
                .environment(store)
                // The menu bar item exists from launch, so it's where the global shortcut starts.
                .task {
                    QuickPanelController.shared.attach(store)
                    // Links from Spotlight and Shortcuts arrive without a URL, so they bring the
                    // window back themselves.
                    LinkRouter.handler = { link in
                        handle(link)
                        NotificationCenter.default.post(name: .reopenMainWindow, object: nil)
                    }
                    GoalSpotlight.update(from: store.data)
                }
        }
        .menuBarExtraStyle(.window)
    }

    private func handle(_ link: DeepLink) {
        switch link {
        case .today: store.route = .today
        case .journal: store.route = .journal
        case .insights: store.route = .insights
        case .awards: store.route = .awards
        case .plan: store.sheet = .plan(DayID(.now))
        case .reflect: store.sheet = .reflect(DayID(.now))
        case .review: store.sheet = .review
        case .goal(let id): store.select(id)
        case .focus(let id): store.focus(onGoal: id)
        case .newGoal: store.sheet = .newGoal
        case .openLink(let goalID, let linkID):
            if let link = store.goal(goalID)?.links.first(where: { $0.id == linkID }) {
                LinkOpener.open(link)
            }
            store.select(goalID)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The Dock icon chosen in Settings → Appearance.
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIconChoice.applySaved()
    }

    /// Keep running in the menu bar after the window closes, so a focus timer stays visible.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Clicking the Dock icon with no window open brings the main window back. The menu-bar
    /// item is always alive, so it listens for this and opens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NotificationCenter.default.post(name: .reopenMainWindow, object: nil) }
        return true
    }
}


struct MomentumCommands: Commands {
    let store: GoalStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Goal…") {
                openWindow(id: "main")
                store.sheet = .newGoal
            }
            .keyboardShortcut("n", modifiers: .command)
            Button("New Note") {
                openWindow(id: "main")
                store.showNote(store.newNote())
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            Button("To-dos from Videos…") {
                openWindow(id: "main")
                store.sheet = .importTodos(link: nil)
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
        }
        CommandMenu("Go") {
            Button("Quick Actions…") {
                openWindow(id: "main")
                store.sheet = .quickActions
            }
            .keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("Today") { show(.today) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Journal") { show(.journal) }
                .keyboardShortcut("2", modifiers: .command)
            Button("Insights") { show(.insights) }
                .keyboardShortcut("3", modifiers: .command)
            Button("Awards") { show(.awards) }
                .keyboardShortcut("4", modifiers: .command)
            Button("Notes") { show(.notes) }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button("Board") { show(.board) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            ForEach(Array(store.engine.activeGoals.prefix(5).enumerated()), id: \.element.id) { index, goal in
                Button { show(.goal(goal.id)) } label: { Label(goal.name, systemImage: goal.symbol) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 5))), modifiers: .command)
            }
        }
        CommandMenu("Journal") {
            Button("Plan Today…") {
                openWindow(id: "main")
                store.sheet = .plan(DayID(.now))
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Reflect on Today…") {
                openWindow(id: "main")
                store.sheet = .reflect(DayID(.now))
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            Button("Week in Review") {
                openWindow(id: "main")
                store.sheet = .review
            }
            .keyboardShortcut("w", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .help) {
            Button("Momentum Help") { showHelp() }
            Button("Report an Issue…") {
                if let url = URL(string: "https://github.com/Leeevai/momentum/issues/new/choose") { NSWorkspace.shared.open(url) }
            }
        }
        CommandMenu("Focus") {
            if let session = store.data.session, let goal = store.goal(session.goalID) {
                Button(session.isRunning ? "Pause \(goal.name)" : "Resume \(goal.name)") { store.togglePause() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Stop and Save") { store.stopFocus() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Focus Mode") {
                    openWindow(id: "main")
                    store.isFocusModePresented = true
                }
                .keyboardShortcut("f", modifiers: [.command, .control])
                if session.plannedDuration != nil {
                    Button("Add 5 Minutes") { store.extendFocus(by: 5) }
                }
                Divider()
                Button("Discard Session") { store.discardFocus() }
            } else if let rest = store.data.rest, let goal = store.goal(rest.goalID) {
                Button("Start Block \(rest.nextBlock) of \(goal.name)") { store.startNextBlock() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button(rest.isOver(at: .now) ? "Done for Now" : "Skip Break") { store.endRest() }
            } else {
                let timeGoals = store.engine.activeGoals.filter { $0.kind == .time }
                if timeGoals.isEmpty {
                    Text("No time goals yet")
                }
                ForEach(timeGoals) { goal in
                    Button { store.toggleFocus(goal) } label: { Label("Start \(goal.name)", systemImage: goal.symbol) }
                }
            }
        }
    }

    private func showHelp() {
        if let url = URL(string: "https://github.com/Leeevai/momentum#readme") { NSWorkspace.shared.open(url) }
    }

    private func show(_ route: Route) {
        openWindow(id: "main")
        store.route = route
    }
}
