import Foundation

enum TodoUpdateMutationValidator {
    private static let rejectedLegacyKeys = Set(["assigned_member_id", "guide_item_id", "user_delta_days"])
    private static let repositoryManagedAuditKeys = Set(["updated_at", "updated_by", "completed_at", "completed_by"])
    private static let allowedShiftIntentKinds = Set(["none", "relativeOffset", "pinned"])
    private static let allowedOffsetKeys = Set(["year", "month", "week_of_year", "day"])

    static func validateBatchUpdate(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) throws {
        try requireNonEmpty(familyId, message: "Family not loaded. Please try again.")
        try requireNonEmpty(
            actorMemberId,
            message: "Unable to save this Todo change because the active parent member is missing."
        )

        for update in updates {
            try requireNonEmpty(update.todoId, message: "Choose a valid Todo before saving changes.")
            try validateUpdateFields(update.fields)
        }
    }

    static func validateTaskTypeUpdate(
        familyId: String,
        updates: [(todoId: String, taskType: TaskType)],
        actorMemberId: String
    ) throws {
        try requireNonEmpty(familyId, message: "Family not loaded. Please try again.")
        try requireNonEmpty(
            actorMemberId,
            message: "Unable to save this Todo change because the active parent member is missing."
        )

        for update in updates {
            try requireNonEmpty(update.todoId, message: "Choose a valid Todo before saving changes.")
        }
    }

    static func validateStatusToggle(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) throws {
        try requireNonEmpty(familyId, message: "Family not loaded. Please try again.")
        try requireNonEmpty(todoId, message: "Choose a valid Todo before saving changes.")
        try requireNonEmpty(
            actorMemberId,
            message: "Unable to save this Todo change because the active parent member is missing."
        )
        guard currentStatus == .pending || currentStatus == .done else {
            throw error("Choose a pending or completed Todo before saving this status change.")
        }
    }

    static func validateMaterializedTodo(_ todo: Todo) throws {
        try requireNonEmpty(
            todo.updatedBy ?? "",
            message: "Unable to save this Todo change because the active parent member is missing."
        )
        try TodoCreateMutationValidator.validateWindow(start: todo.windowStart, end: todo.windowEnd)

        if todo.status == .done {
            try requireNonEmpty(
                todo.completedBy ?? "",
                message: "Completed Todos require the completing parent member before saving."
            )
            guard todo.completedAt != nil else {
                throw error("Completed Todos require a completion time before saving.")
            }
        }

        try todo.persistenceContract.validatePersistence()
    }

    private static func validateUpdateFields(_ fields: [String: Any]) throws {
        if let rejectedKey = fields.keys.first(where: { rejectedLegacyKeys.contains($0) }) {
            throw error("Todo update contains unsupported legacy field: \(rejectedKey).")
        }
        if let auditKey = fields.keys.first(where: { repositoryManagedAuditKeys.contains($0) }) {
            throw error("Todo update contains repository-managed audit field: \(auditKey).")
        }

        try validateStatus(fields["status"])
        try validateLifecyclePayload(fields)
        try validatePrecision(fields["precision"])
        try validateTaskType(fields["task_type"])
        try validateDateWindow(fields)

        if let shiftIntent = fields["shift_intent"] {
            try validateShiftIntent(shiftIntent)
        }
    }

    private static func validateLifecyclePayload(_ fields: [String: Any]) throws {
        guard let statusRaw = fields["status"] as? String,
              let status = TodoStatus(rawValue: statusRaw) else { return }

        switch status {
        case .archived:
            try validateRecoverablePreviousStatus(
                fields["previous_status"],
                message: "Archived Todos require a recoverable previous status before saving."
            )
            try requirePresentNonNull(
                fields["archived_at"],
                message: "Archived Todos require an archive time before saving."
            )
            try requireNonEmpty(
                fields["archived_by"] as? String ?? "",
                message: "Archived Todos require the archiving parent member before saving."
            )
        case .deleted:
            try validateRecoverablePreviousStatus(
                fields["previous_status"],
                message: "Deleted Todos require a recoverable previous status before saving."
            )
            try requirePresentNonNull(
                fields["deleted_at"],
                message: "Deleted Todos require a deletion time before saving."
            )
            try requirePresentNonNull(
                fields["pending_purge_at"],
                message: "Deleted Todos require a purge deadline before saving."
            )
        case .pending, .done, .skipped, .open:
            return
        }
    }

    private static func validateRecoverablePreviousStatus(_ value: Any?, message: String) throws {
        let previousStatus = (value as? String).flatMap(TodoStatus.init(rawValue:))
        guard previousStatus?.isRemoved == false, previousStatus != .open else {
            throw error(message)
        }
    }

    private static func requirePresentNonNull(_ value: Any?, message: String) throws {
        guard let value, !(value is NSNull) else {
            throw error(message)
        }
    }

    private static func validateTaskType(_ value: Any?) throws {
        if let taskTypeRaw = value as? String, TaskType(rawValue: taskTypeRaw) == nil {
            throw error("Choose a valid Todo type before saving changes.")
        }
        if let value, !(value is String) && !(value is NSNull) {
            throw error("Choose a valid Todo type before saving changes.")
        }
    }

    private static func validateStatus(_ value: Any?) throws {
        if let statusRaw = value as? String {
            guard let status = TodoStatus(rawValue: statusRaw), status != .open else {
                throw error("Choose a valid Todo status before saving changes.")
            }
        }
        if let value, !(value is String) {
            throw error("Choose a valid Todo status before saving changes.")
        }
    }

    private static func validatePrecision(_ value: Any?) throws {
        if let precisionRaw = value as? String, Precision(rawValue: precisionRaw) == nil {
            throw error("Choose a valid Todo precision before saving changes.")
        }
        if let value, !(value is String) {
            throw error("Choose a valid Todo precision before saving changes.")
        }
    }

    private static func validateDateWindow(_ fields: [String: Any]) throws {
        try validateDateString(fields["window_start"])
        try validateDateString(fields["window_end"])
        if let start = fields["window_start"] as? String,
           let end = fields["window_end"] as? String {
            try TodoCreateMutationValidator.validateWindow(start: start, end: end)
        }
    }

    private static func validateDateString(_ value: Any?) throws {
        guard let value else { return }
        guard let string = value as? String else {
            throw error("Choose a valid date-only schedule before saving this Todo.")
        }
        _ = try TodoCreateMutationValidator.validateWindow(start: string, end: string)
    }

    private static func validateShiftIntent(_ value: Any) throws {
        guard let data = value as? [String: Any],
              let kind = data["kind"] as? String,
              allowedShiftIntentKinds.contains(kind) else {
            throw error("Choose a valid shift intent before saving changes.")
        }

        if kind == "relativeOffset" {
            guard let offset = data["offset"] as? [String: Any] else {
                throw error("Choose a valid shift offset before saving changes.")
            }
            let unsupportedKeys = Set(offset.keys).subtracting(allowedOffsetKeys)
            guard unsupportedKeys.isEmpty else {
                let fields = unsupportedKeys.sorted().joined(separator: ", ")
                throw error("shiftIntent.relativeOffset uses unsupported schedule fields: \(fields).")
            }
            guard offset.values.allSatisfy({ $0 is Int }) else {
                throw error("Choose a valid shift offset before saving changes.")
            }
        }
    }

    private static func requireNonEmpty(_ value: String, message: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw error(message)
        }
    }

    private static func error(_ message: String) -> NSError {
        NSError(
            domain: "TodoUpdateMutationValidator",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
