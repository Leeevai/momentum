import Foundation
import MomentumCore

/// The board, as its screen changes it: each an undoable step.
extension GoalStore {
    /// Puts a goal, project or note in a column (nil: "No status"), before another card or last.
    func moveCard(_ id: UUID, to columnID: UUID?, before nextID: UUID? = nil) {
        guard id != nextID, data.boardItem(id) != nil else { return }
        perform("Move Card") { $0.moveCard(id, to: columnID, before: nextID) }
    }

    func addColumn(named name: String) {
        let used = Set(data.columns.map(\.color))
        let color = GoalColor.suggestionOrder.first { !used.contains($0) } ?? .gray
        perform("Add Column") { _ = $0.addColumn(name: name, color: color) }
    }

    func renameColumn(_ id: UUID, to name: String) {
        perform("Rename Column") { $0.updateColumn(id) { $0.name = name } }
    }

    func setColor(_ color: GoalColor, ofColumn id: UUID) {
        perform("Change Column Color") { $0.updateColumn(id) { $0.color = color } }
    }

    /// Moves a column one place left (-1) or right (1).
    func moveColumn(_ id: UUID, by offset: Int) {
        var ids = data.columns.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return }
        ids.swapAt(index, index + offset)
        perform("Move Column") { $0.reorderColumns(ids) }
    }

    func deleteColumn(_ id: UUID) {
        perform("Delete Column") { $0.deleteColumn(id) }
    }
}
