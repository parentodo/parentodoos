import Foundation

struct CustomTodoResolvedWindow: Sendable, Equatable {
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?
}

struct CustomTodoDocumentPlan: Sendable, Equatable {
    let todoId: String
    let title: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?

    func values(actorMemberId: String, dueAtValue: Any, createdAt: Any, updatedAt: Any) -> [String: Any] {
        [
            "title": title,
            "guide_id": NSNull(),
            "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(),
            "subscription_id": NSNull(),
            "guide_version": NSNull(),
            "subject_kind": subjectKind.rawValue,
            "subject_member_id": subjectMemberId.map { $0 as Any } ?? NSNull(),
            "anchor_ref": NSNull(),
            "anchor_offset": NSNull(),
            "schedule_rule": NSNull(),
            "shift_intent": [
                "kind": "pinned",
                "start": windowStart,
                "end": windowEnd,
                "precision": precision.rawValue
            ] as [String: String],
            "sort_order": CustomTodoDocumentBuilder.sortOrder,
            "window_start": windowStart,
            "window_end": windowEnd,
            "precision": precision.rawValue,
            "due_at": dueAtValue,
            "status": TodoStatus.pending.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": NSNull(),
            "created_at": createdAt,
            // OQ2 (account deletion, owner 2026-11-25): the parent who created it. The drain runs as that parent.
            "created_by_member_id": actorMemberId,
            "updated_at": updatedAt,
            "updated_by": actorMemberId
        ]
    }
}

enum CustomTodoDocumentBuilder {
    static let sortOrder = 9_007_199_254_740_991

    // Canonical id formula, shared with functions/src/custom-todos.js: the server and the
    // client must derive the same document id or the receipt lookup cannot authorize the write.
    static func todoId(operationId: String, subjectMemberId: String?) -> String {
        let subject = subjectMemberId.map(jsonStringLiteral) ?? "null"
        let identity = "{\"operationId\":\(jsonStringLiteral(operationId)),\"subjectMemberId\":\(subject)}"
        return "custom-" + String(identity.sha256HexDigest().prefix(40))
    }

    static func plans(
        operationId: String,
        payload: TodoCustomTodoCreatePayload,
        window: CustomTodoResolvedWindow
    ) -> [CustomTodoDocumentPlan] {
        let title = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subjects: [String?] = payload.subjectKind == .member
            ? payload.memberIds.sorted().map { Optional($0) }
            : [nil]
        return subjects.map { subjectMemberId in
            CustomTodoDocumentPlan(
                todoId: todoId(operationId: operationId, subjectMemberId: subjectMemberId),
                title: title,
                subjectKind: subjectMemberId == nil ? .family : .member,
                subjectMemberId: subjectMemberId,
                windowStart: window.windowStart,
                windowEnd: window.windowEnd,
                precision: window.precision,
                dueAt: window.dueAt
            )
        }
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let encoded = String(data: data, encoding: .utf8),
              encoded.count >= 2 else {
            return "\"\""
        }
        return String(encoded.dropFirst().dropLast())
    }
}
