import Foundation
import FirebaseFirestore

extension TodoRepository {
    nonisolated static func statusToggleFieldsForTransaction(
        currentStatus: TodoStatus,
        actorMemberId: String
    ) -> [String: Any] {
        let newStatus: TodoStatus = currentStatus == .pending ? .done : .pending
        var updates: [String: Any] = [
            "status": newStatus.rawValue,
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]

        if newStatus == .done {
            updates["completed_at"] = FieldValue.serverTimestamp()
            updates["completed_by"] = actorMemberId
        } else {
            updates["completed_at"] = NSNull()
            updates["completed_by"] = NSNull()
        }

        return updates
    }

    nonisolated static func normalizedBatchUpdateFieldsForTransaction(
        _ fields: [String: Any],
        actorMemberId: String
    ) -> [String: Any] {
        var normalizedFields = fields
        normalizedFields["updated_at"] = FieldValue.serverTimestamp()
        normalizedFields["updated_by"] = actorMemberId
        if let statusRaw = normalizedFields["status"] as? String,
           let status = TodoStatus(rawValue: statusRaw) {
            if status == .done {
                normalizedFields["completed_at"] = normalizedFields["completed_at"]
                    ?? FieldValue.serverTimestamp()
                normalizedFields["completed_by"] = actorMemberId
            } else if status.isActive {
                normalizedFields["completed_at"] = NSNull()
                normalizedFields["completed_by"] = NSNull()
            }
        }

        return normalizedFields
    }

    nonisolated func statusToggleFields(
        currentStatus: TodoStatus,
        actorMemberId: String
    ) -> [String: Any] {
        let newStatus: TodoStatus = currentStatus == .pending ? .done : .pending
        var updates: [String: Any] = [
            "status": newStatus.rawValue,
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]

        if newStatus == .done {
            updates["completed_at"] = FieldValue.serverTimestamp()
            updates["completed_by"] = actorMemberId
        } else {
            updates["completed_at"] = NSNull()
            updates["completed_by"] = NSNull()
        }

        return updates
    }

    nonisolated func normalizedBatchUpdateFields(
        _ fields: [String: Any],
        actorMemberId: String
    ) -> [String: Any] {
        var normalizedFields = fields
        normalizedFields["updated_at"] = FieldValue.serverTimestamp()
        normalizedFields["updated_by"] = actorMemberId
        if let statusRaw = normalizedFields["status"] as? String,
           let status = TodoStatus(rawValue: statusRaw) {
            if status == .done {
                normalizedFields["completed_at"] = normalizedFields["completed_at"]
                    ?? FieldValue.serverTimestamp()
                normalizedFields["completed_by"] = actorMemberId
            } else if status.isActive {
                normalizedFields["completed_at"] = NSNull()
                normalizedFields["completed_by"] = NSNull()
            }
        }

        return normalizedFields
    }
}
