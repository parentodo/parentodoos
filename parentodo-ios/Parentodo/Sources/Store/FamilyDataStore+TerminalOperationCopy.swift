import Foundation

// The words a terminal operation is reported with, by operation kind and error code: the ops listener's alert, and
// the alert of an op this device ended itself (LC5e, LocallyEndedOperationLog).
extension FamilyDataStore {
    nonisolated static func terminalOperationKey(
        kind: TodoMutationKind, code: TodoMutationErrorCode?
    ) -> (key: String, defaultValue: String) {
        switch kind {
        case .customTodoCreate:
            return ("store.custom_todo.error.save_failed", "The Todo could not be saved.")
        case .guideCreate:
            return GuideFailureCopy.create.entry(for: code)
        case .guideUnsubscribe:
            return GuideFailureCopy.remove.entry(for: code)
        case .guideUpgrade:
            return GuideFailureCopy.upgrade.entry(for: code)
        case .statusTransition, .scheduleShift, .softDeleteTodo, .archiveTodo, .restoreTodo,
             .undoDeleteTodo, .permanentlyDeleteTodo:
            return switch code {
            case .stale:
                ("store.todo.error.stale", "The Todo was not saved because the family data changed.")
            case .invalidRequest, .schema, .scheduleInPast:
                ("store.todo.error.invalid_request", "The Todo could not be saved.")
            case .permissionDenied:
                ("store.todo.error.permission_denied", "The Todo was not saved because permission was denied.")
            case .notFound:
                ("store.todo.error.not_found", "The Todo could not be saved because it is no longer available.")
            case .unauthenticated:
                ("store.todo.error.unauthenticated", "The Todo was not saved because you are signed out.")
            case .network, .server, .none:
                ("store.todo.error.invalid_request", "The Todo could not be saved.")
            }
        }
    }

    nonisolated static func terminalOperationMessage(kind: TodoMutationKind, code: TodoMutationErrorCode?) -> String {
        // SR-083 (Q-09): the same words as the live refusal, so a late-drained shift reads as past, not stale.
        // A create was never moved, so it says it was not added (N-4).
        if code == .scheduleInPast {
            return kind == .customTodoCreate
                ? ErrorText.customTodoCreateScheduleInPast
                : ErrorText.lifecycleScheduleInPast
        }
        let entry = terminalOperationKey(kind: kind, code: code)
        return AppStrings.family(entry.key, defaultValue: entry.defaultValue)
    }

    /// LC5e (review sync-d-d7): the alert of an op this device ended itself, until the user dismisses it once.
    var locallyEndedAlertMessage: String? {
        guard let familyId, let entry = locallyEndedOperations.pendingAlert(familyId: familyId) else { return nil }
        return Self.terminalOperationMessage(
            kind: TodoMutationKind(rawValue: entry.kind) ?? .scheduleShift,
            code: TodoMutationErrorCode(rawValue: entry.code)
        )
    }

    func dismissLocallyEndedAlert() {
        guard let familyId, let entry = locallyEndedOperations.pendingAlert(familyId: familyId) else { return }
        locallyEndedOperations.markAlerted(entry)
    }
}
