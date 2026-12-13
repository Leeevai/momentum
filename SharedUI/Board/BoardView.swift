import MomentumCore
import SwiftUI

/// Goals, projects and notes in columns that scroll sideways, as a GitHub project's board: drag a
/// card to another column or another place, and shape the columns to the way you work.
struct BoardView: View {
    @Environment(GoalStore.self) private var store
    /// Opens a card's page.
    let open: (BoardDestination) -> Void

    @AppStorage("board.filter") private var storedFilter = ""
    @AppStorage("board.showsNoStatus") private var showsNoStatus = true
    @State private var addingColumn = false
    @State private var newColumnName = ""
    /// The lane scrolled to the leading edge, so the board can settle on a whole lane when one
    /// is added or deleted.
    @State private var scrolledLane: BoardLane.ID?

    private var filter: BoardFilter { BoardFilter(stored: storedFilter) }

    /// After lanes change, show a new one, or the neighbour of one just deleted, instead of
    /// stopping between two.
    private func settle(from old: [BoardLane.ID], to new: [BoardLane.ID]) {
        if let added = new.first(where: { !old.contains($0) }), new.count > old.count {
            withAnimation { scrolledLane = added }
        } else if let current = scrolledLane, !new.contains(current), let index = old.firstIndex(of: current) {
            withAnimation { scrolledLane = new.isEmpty ? nil : new[min(index, new.count - 1)] }
        }
    }

    var body: some View {
        let lanes = store.data.boardLanes(filter, showsNoStatus: showsNoStatus)
        VStack(alignment: .leading, spacing: 0) {
            filterBar
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(lanes) { lane in
                        BoardLaneView(lane: lane, columns: store.data.columns, open: open,
                                      hideNoStatus: { showsNoStatus = false })
                            .containerRelativeFrame(.horizontal) { width, _ in min(300, width * 0.86) }
                    }
                    addColumnButton
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $scrolledLane, anchor: .leading)
            .scrollIndicators(.hidden)
            .onChange(of: lanes.map(\.id)) { old, new in settle(from: old, to: new) }
        }
        .background(Aurora())
        .navigationTitle("Board")
        .alert("New column", isPresented: $addingColumn) {
            TextField("Name", text: $newColumnName)
            Button("Add") {
                store.addColumn(named: newColumnName)
                newColumnName = ""
            }
            Button("Cancel", role: .cancel) { newColumnName = "" }
        } message: {
            Text("A stage your work moves through, like Review or Waiting.")
        }
    }

    // MARK: - Filters

    /// What's shown: kinds as toggles, one group or all, and whether "No status" shows.
    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(BoardKind.allCases) { kind in
                    let isOn = filter.kinds.contains(kind)
                    Button {
                        var next = filter
                        if isOn { next.kinds.remove(kind) } else { next.kinds.insert(kind) }
                        // Never nothing: turning off the last kind leaves it on.
                        if !next.kinds.isEmpty { storedFilter = next.stored }
                    } label: {
                        Label(kind.title, systemImage: kind.symbol)
                    }
                    .buttonStyle(FilterChipStyle(isOn: isOn))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                groupMenu
                Button {
                    showsNoStatus.toggle()
                } label: {
                    Label("No status", systemImage: showsNoStatus ? "tray.full" : "tray")
                }
                .buttonStyle(FilterChipStyle(isOn: showsNoStatus))
                .accessibilityAddTraits(showsNoStatus ? .isSelected : [])
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }

    private var groupMenu: some View {
        let groups = store.data.allGroups()
        let current = filter.groupID.flatMap { id in groups.first { $0.id == id } }
        return Menu {
            Button("All groups") { setGroup(nil) }
            Divider()
            ForEach(groups) { group in
                Button {
                    setGroup(group.id)
                } label: {
                    Label(group.name, systemImage: group.symbol)
                }
            }
        } label: {
            HStack(spacing: 6) {
                if let current {
                    OrganizationIcon(symbol: current.symbol, color: current.color, size: 16)
                } else {
                    Image(systemName: "square.stack")
                }
                Text(current?.name ?? "All groups")
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(FilterChipStyle(isOn: current != nil))
        .fixedSize()
    }

    private func setGroup(_ id: UUID?) {
        var next = filter
        next.groupID = id
        storedFilter = next.stored
    }

    private var addColumnButton: some View {
        Button {
            addingColumn = true
        } label: {
            Label("Add column", systemImage: "plus")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 160, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: GlassTokens.surfaceRadius, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .foregroundStyle(.tertiary))
    }
}

// MARK: - A column

private struct BoardLaneView: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    let lane: BoardLane
    let columns: [BoardColumn]
    let open: (BoardDestination) -> Void
    let hideNoStatus: () -> Void

    @State private var isTargeted = false
    /// The card a drag hovers over, which the dropped card goes before.
    @State private var targetedCard: UUID?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false

    var body: some View {
        let tokens = GlassTokens(colorScheme)
        let shape = RoundedRectangle(cornerRadius: GlassTokens.surfaceRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(tokens.divider).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(lane.items) { item in
                        card(item)
                    }
                    if lane.items.isEmpty {
                        Text(lane.column == nil ? "Everything has a status." : "Drag cards here.")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 64)
                    }
                }
                .padding(8)
            }
            .scrollIndicators(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(shape.fill(tokens.raised))
        .overlay {
            shape.strokeBorder(isTargeted ? tint.opacity(0.7) : tokens.rim, lineWidth: GlassTokens.rimWidth)
        }
        .dropDestination(for: String.self) { ids, _ in
            drop(ids, before: nil)
        } isTargeted: { isTargeted = $0 }
        .alert("Rename column", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") { if let id = lane.column?.id { store.renameColumn(id, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(lane.column?.name ?? "column")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Column", role: .destructive) { if let id = lane.column?.id { store.deleteColumn(id) } }
        } message: {
            Text("Its cards move to No status. You can undo this.")
        }
    }

    private var tint: Color { lane.column?.color.swatch ?? .secondary }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(lane.column?.color.swatch ?? Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)
            Text(lane.column?.name ?? "No status")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Badge(text: "\(lane.items.count)")
                .monospacedDigit()
            Spacer(minLength: 4)
            Menu {
                menu
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(lane.column?.name ?? "No status") options")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 42)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var menu: some View {
        if let column = lane.column {
            Button("Rename…", systemImage: "pencil") {
                newName = column.name
                renaming = true
            }
            Picker(selection: Binding(get: { column.color }, set: { store.setColor($0, ofColumn: column.id) })) {
                ForEach(GoalColor.allCases) { color in
                    Text(color.rawValue.capitalized).tag(color)
                }
            } label: {
                Label("Color", systemImage: "paintpalette")
            }
            .pickerStyle(.menu)
            let index = columns.firstIndex { $0.id == column.id } ?? 0
            Button("Move Left", systemImage: "arrow.left") { store.moveColumn(column.id, by: -1) }
                .disabled(index == 0)
            Button("Move Right", systemImage: "arrow.right") { store.moveColumn(column.id, by: 1) }
                .disabled(index >= columns.count - 1)
            Divider()
            Button("Delete Column…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                .disabled(!store.data.canDeleteColumn(column.id))
        } else {
            Button("Hide No Status", systemImage: "eye.slash", action: hideNoStatus)
        }
    }

    private func card(_ item: BoardItem) -> some View {
        // Read now, while the lane is drawn: the drag preview below runs later, outside any view
        // update, where the environment can't be read.
        let store = store
        return Button {
            open(item.destination)
        } label: {
            BoardCardView(item: item, isTargeted: targetedCard == item.id)
        }
        .buttonStyle(.plain)
        .draggable(item.id.uuidString) {
            // The preview is drawn apart from the screen, without its environment: hand it the
            // store the card and the palette read, or it traps the moment a drag starts. The
            // store goes outermost, since `storePalette` reads it too.
            BoardCardView(item: item, isTargeted: true)
                .frame(width: 260)
                .storePalette()
                .environment(store)
        }
        .dropDestination(for: String.self) { ids, _ in
            drop(ids, before: item.id)
        } isTargeted: { hovering in
            if hovering { targetedCard = item.id } else if targetedCard == item.id { targetedCard = nil }
        }
        .contextMenu { cardMenu(item) }
        .accessibilityActions {
            ForEach(otherColumns(than: lane.column?.id), id: \.id) { column in
                Button("Move to \(column.name)") { store.moveCard(item.id, to: column.id) }
            }
        }
    }

    @ViewBuilder private func cardMenu(_ item: BoardItem) -> some View {
        Button("Open", systemImage: "arrow.up.forward.square") { open(item.destination) }
        Menu {
            ForEach(columns) { column in
                Button {
                    store.moveCard(item.id, to: column.id)
                } label: {
                    if column.id == lane.column?.id { Label(column.name, systemImage: "checkmark") } else { Text(column.name) }
                }
            }
            Divider()
            Button("No status") { store.moveCard(item.id, to: nil) }
        } label: {
            Label("Move to", systemImage: "arrow.right.square")
        }
        if case .note(let note) = item {
            Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") {
                store.perform(note.isPinned ? "Unpin Note" : "Pin Note") { $0.setNotePinned(note.id, !note.isPinned) }
            }
        }
    }

    private func otherColumns(than id: UUID?) -> [BoardColumn] {
        columns.filter { $0.id != id }
    }

    /// A dropped card goes into this lane, before `nextID` or last. Text dropped from elsewhere
    /// that isn't one of the board's items is left alone.
    private func drop(_ ids: [String], before nextID: UUID?) -> Bool {
        targetedCard = nil
        guard let id = ids.first.flatMap(UUID.init(uuidString:)), store.data.boardItem(id) != nil, id != nextID else { return false }
        withAnimation(GlassTokens.motion) {
            store.moveCard(id, to: lane.column?.id, before: nextID)
        }
        return true
    }
}

/// A filter's toggle: a quiet pill, filled while on.
private struct FilterChipStyle: ButtonStyle {
    let isOn: Bool
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let tokens = GlassTokens(colorScheme)
        let shape = RoundedRectangle(cornerRadius: GlassTokens.controlRadius, style: .continuous)
        configuration.label
            .font(.subheadline.weight(.medium))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(shape.fill(isOn ? tokens.controlFill : tokens.fill))
            .overlay(shape.strokeBorder(tokens.rim, lineWidth: GlassTokens.rimWidth))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(shape)
    }
}
