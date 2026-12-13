import Foundation
import MomentumCore

/// Groups and projects, as the screens change them: each an undoable step.
extension GoalStore {
    func select(project id: UUID) { route = .project(id) }

    func deleteGroup(_ group: GoalGroup) {
        perform("Delete Group") { $0.deleteGroup(group.id) }
    }

    func archiveGroup(_ group: GoalGroup) {
        perform("Archive Group") { $0.archiveGroup(group.id) }
    }

    func deleteProject(_ project: Project) {
        perform("Delete Project") { $0.deleteProject(project.id) }
    }

    func setStatus(_ status: ProjectStatus, of project: Project) {
        perform("Change Status") { $0.setProjectStatus(project.id, status) }
    }

    func archiveProject(_ project: Project) {
        perform(project.isArchived ? "Restore Project" : "Archive Project") { data in
            if project.isArchived { data.unarchiveProject(project.id) } else { data.archiveProject(project.id) }
        }
    }

    /// Puts a goal in a project (nil: out of it, staying in the project's group).
    func setProject(_ projectID: UUID?, for goal: Goal) {
        perform("Move Goal") { $0.setProject(projectID, forGoal: goal.id) }
    }

    /// Puts a goal straight in a group (nil: none), out of any project.
    func setGroup(_ groupID: UUID?, for goal: Goal) {
        perform("Move Goal") { $0.setGroup(groupID, forGoal: goal.id) }
    }

    /// Starts a new goal that goes into `projectID` once it's saved.
    func newGoal(inProject projectID: UUID) {
        newGoalProjectID = projectID
        sheet = .newGoal
    }
}
