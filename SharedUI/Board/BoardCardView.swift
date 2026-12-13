import MomentumCore
import SwiftUI

/// A card on the board: what it is and where it lives on a quiet line, its name, and a line of
/// where it stands: a goal's progress for now, a project's status and due date, a note's text.
struct BoardCardView: View {
    @Environment(GoalStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    let item: BoardItem
    var isTargeted = false

    var body: some View {
        let tokens = GlassTokens(colorScheme)
        let shape = RoundedRectangle(cornerRadius: GlassTokens.controlRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            kindLine
            Text(item.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            details
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(tokens.fill))
        .overlay {
            shape.strokeBorder(isTargeted ? Color.accent.opacity(0.7) : tokens.rim, lineWidth: GlassTokens.rimWidth)
        }
        // Where a dragged card would land: a line above this one.
        .overlay(alignment: .top) {
            if isTargeted {
                Capsule().fill(Color.accent).frame(height: 2).offset(y: -5)
            }
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it. Drag to move it to another column.")
    }

    private var kindLine: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .imageScale(.small)
            Text(item.kind.singular)
            if let group {
                Text("·")
                OrganizationIcon(symbol: group.symbol, color: group.color, size: 14)
                Text([group.name, project?.name].compactMap { $0 }.joined(separator: " › "))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var details: some View {
        switch item {
        case .goal(let goal):
            HStack(spacing: 6) {
                GoalRing(goal: goal, lineWidth: 2.5, showsIcon: false)
                    .frame(width: 14, height: 14)
                GoalProgressText(goal: goal)
                Spacer(minLength: 0)
                let streak = store.engine.streak(for: goal, now: store.now).current
                if streak > 1 {
                    Label("\(streak)", systemImage: "flame")
                        .labelStyle(.titleAndIcon)
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .project(let project):
            let progress = store.engine.progress(of: project, now: store.now)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if project.status != .active {
                        Badge(text: project.status.title, tint: project.status.badgeTint)
                    }
                    if let due = project.dueDate {
                        Label(due.formatted(.dateTime.month(.abbreviated).day()), systemImage: "calendar")
                            .foregroundStyle(progress.isOverdue ? Color.attention : .secondary)
                    }
                    Spacer(minLength: 0)
                    if progress.goalCount > 0 {
                        Text("\(progress.goalsDone)/\(progress.goalCount)")
                            .monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if progress.goalCount > 0 {
                    ProgressLine(fraction: progress.fraction, color: project.color.swatch)
                }
            }
        case .note(let note):
            VStack(alignment: .leading, spacing: 4) {
                if !note.preview.isEmpty {
                    Text(note.preview)
                        .lineLimit(2)
                }
                HStack(spacing: 4) {
                    if note.isPinned { Image(systemName: "pin.fill").imageScale(.small) }
                    Text(note.updatedAt, format: .relative(presentation: .named))
                }
                .foregroundStyle(.tertiary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var symbol: String {
        switch item {
        case .goal(let goal): goal.symbol
        case .project(let project): project.symbol
        case .note: BoardKind.notes.symbol
        }
    }

    private var tint: Color {
        switch item {
        case .goal(let goal): goal.color.swatch
        case .project(let project): project.color.swatch
        case .note: .secondary
        }
    }

    private var group: GoalGroup? {
        let data = store.data
        let id: UUID? = switch item {
        case .goal(let goal): data.groupID(of: goal)
        case .project(let project): project.groupID
        case .note(let note): data.groupID(of: note)
        }
        return id.flatMap { id in data.allGroups(includingArchived: true).first { $0.id == id } }
    }

    /// The project a goal or note is in, named after its group; a project card is the project.
    private var project: Project? {
        let id: UUID? = switch item {
        case .goal(let goal): goal.projectID
        case .project: nil
        case .note(let note): note.projectID
        }
        return id.flatMap(store.data.project)
    }
}

/// A thin bar of how far along something is.
private struct ProgressLine: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color).frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
