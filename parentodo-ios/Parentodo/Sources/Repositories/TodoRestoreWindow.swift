import Foundation

/// The anchor documents a restore transaction read: the anchor owner Member and the Guide subscription.
struct TodoRestoreAnchorDocuments {
    let member: [String: Any]?
    let subscription: [String: Any]?
}

/// Q-07 (SR-095) mirror of functions/src/restore-window.js. Restoring an archived Todo to pending recomputes its
/// window from the current anchor + rule + stored offset. A done or skipped restore, a pinned Todo and a Todo whose
/// anchor is unknown keep the stored window. A window that ends before today is written as is (SR-015).
enum TodoRestoreWindow {
    struct AnchorDocumentIds: Equatable {
        let memberId: String
        let subscriptionId: String?
    }

    nonisolated static func anchorDocumentIds(todoId: String, todoData: [String: Any]) -> AnchorDocumentIds? {
        guard let todo = recomputable(todoId: todoId, todoData: todoData),
              let ref = todo.anchorRef else { return nil }
        return AnchorDocumentIds(memberId: ref.ownerMemberId, subscriptionId: todo.subscriptionId)
    }

    /// The window_start/window_end to add to the restore payload, or [:] to keep the stored window.
    nonisolated static func fields(
        todoId: String,
        todoData: [String: Any],
        anchors: TodoRestoreAnchorDocuments?
    ) -> [String: Any] {
        guard let anchors,
              let todo = recomputable(todoId: todoId, todoData: todoData),
              let rule = todo.scheduleRule,
              let ref = todo.anchorRef,
              let civilDate = anchorCivilDate(kind: ref.kind, anchors: anchors),
              let anchor = CivilDatePolicy.parse(civilDate) else { return [:] }
        let offset: DateComponents?
        if case .relativeOffset(let components) = todo.shiftIntent ?? .unchanged {
            offset = components
        } else {
            offset = nil
        }
        guard let window = ScheduleShiftReplay.window(anchor: anchor, rule: rule, offset: offset) else { return [:] }
        return ["window_start": window.windowStart, "window_end": window.windowEnd]
    }

    nonisolated private static func recomputable(todoId: String, todoData: [String: Any]) -> Todo? {
        guard todoData["previous_status"] as? String == TodoStatus.pending.rawValue,
              let todo = TodoRepository.todoFromTransactionData(id: todoId, data: todoData),
              todo.scheduleRule != nil,
              todo.anchorRef != nil,
              todo.shiftIntent?.isPinned != true else { return nil }
        return todo
    }

    /// functions/src/lifecycle-dates.js guideAnchorCivilDate: a birth or due date comes from the Member's
    /// birth_civil_date, never from a subscription anchor; any other kind from a reconciled subscription anchor.
    nonisolated private static func anchorCivilDate(kind: AnchorKind, anchors: TodoRestoreAnchorDocuments) -> String? {
        switch kind {
        case .birthDate, .dueDate:
            guard let date = anchors.member?["birth_civil_date"] as? String, CivilDatePolicy.isCanonical(date) else {
                return nil
            }
            return date
        case .schoolEntryDate, .weddingDate:
            guard let subscription = anchors.subscription,
                  subscription["anchor_backfill"] as? String != "conflict",
                  let anchor = subscription["anchor"] as? [String: Any],
                  anchor["kind"] as? String == kind.rawValue,
                  let date = anchor["date"] as? String,
                  CivilDatePolicy.isCanonical(date) else { return nil }
            return date
        }
    }
}
