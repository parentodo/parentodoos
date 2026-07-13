import Foundation

extension TodoLifecycleViewModel {
    func runValidatedTransition(
        store: FamilyDataStore,
        todo: Todo,
        action: (TodoStatusTransitionService, String, Date, Bool) throws -> Void
    ) {
        errorMessage = nil
        do {
            let actorMemberId = try store.currentActorMemberId()
            try action(
                transitionService,
                actorMemberId,
                nowProvider(),
                archivedMemberProtected(todo, store: store)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func canApply(_ action: TodoLifecycleAction, to todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        do {
            switch action {
            case .archive:
                _ = try transitionService.archive(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider()
                )
            case .restore:
                _ = try transitionService.restore(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider(),
                    archivedMemberProtected: archivedMemberProtected(todo, store: store)
                )
            case .softDelete:
                _ = try transitionService.softDelete(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider(),
                    archivedMemberProtected: archivedMemberProtected(todo, store: store)
                )
            case .undoDelete:
                _ = try transitionService.undoDelete(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider(),
                    archivedMemberProtected: archivedMemberProtected(todo, store: store)
                )
            case .purge:
                return false
            }
            return true
        } catch {
            return false
        }
    }

    func isArchivedMemberProtected(_ todo: Todo, store: FamilyDataStore) -> Bool {
        archivedMemberProtected(todo, store: store)
    }

    func archivedMemberProtected(_ todo: Todo, store: FamilyDataStore?) -> Bool {
        guard let store else { return false }
        guard let subjectMemberId = todo.subjectMemberId else { return false }
        return store.members.first { $0.id == subjectMemberId }?.isArchived == true
    }
}
