import Foundation
@preconcurrency import FirebaseFirestore

private struct TodoMutationOperationDocumentMetadata {
    let type: TodoMutationKind
    let actorUID: String
    let actorMemberId: String
    let state: TodoMutationState
    let attemptCount: Int
    let lastErrorCode: TodoMutationErrorCode?
    let createdAt: Date
    let updatedAt: Date

    init?(data: [String: Any]) {
        guard let schemaVersion = data["schema_version"] as? Int,
              schemaVersion == TodoMutationOperationSchema.version,
              let rawType = data["type"] as? String,
              let type = TodoMutationKind(rawValue: rawType),
              let actorUID = data["actor_uid"] as? String,
              let actorMemberId = data["actor_member_id"] as? String,
              let rawState = data["state"] as? String,
              let state = TodoMutationState(rawValue: rawState),
              let attemptCount = data["attempt_count"] as? Int,
              let lastErrorCode = Self.errorCode(from: data["last_error_code"]) else {
            return nil
        }
        self.type = type
        self.actorUID = actorUID
        self.actorMemberId = actorMemberId
        self.state = state
        self.attemptCount = attemptCount
        self.lastErrorCode = lastErrorCode
        self.createdAt = (data["created_at"] as? Timestamp)?.dateValue() ?? .distantPast
        self.updatedAt = (data["updated_at"] as? Timestamp)?.dateValue() ?? createdAt
    }

    private static func errorCode(from value: Any?) -> TodoMutationErrorCode?? {
        guard let value, !(value is NSNull) else { return .some(nil) }
        guard let rawValue = value as? String,
              let errorCode = TodoMutationErrorCode(rawValue: rawValue) else {
            return nil
        }
        return .some(errorCode)
    }
}

extension TodoRepository {
    nonisolated static func operationDocumentData(_ operation: TodoMutationOperation) -> [String: Any] {
        [
            "schema_version": operation.schemaVersion,
            "type": operation.type.rawValue,
            "actor_uid": operation.actorUID,
            "actor_member_id": operation.actorMemberId,
            "payload": TodoMutationOperationPayloadEncoder.data(from: operation.payload),
            // A server stamp is unresolved in the local cache, which collapsed every
            // queued operation to .distantPast and drained them in UUID order.
            "created_at": Timestamp(date: operation.createdAt),
            "state": operation.state.rawValue,
            "attempt_count": operation.attemptCount,
            "last_error_code": operation.lastErrorCode?.rawValue as Any? ?? NSNull(),
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    nonisolated static func operationFromDocument(
        id: String,
        familyId: String,
        data: [String: Any]?
    ) -> TodoMutationOperation? {
        guard let data,
              let metadata = TodoMutationOperationDocumentMetadata(data: data),
              let payloadData = data["payload"] as? [String: Any],
              let payload = TodoMutationOperationPayloadDecoder.payload(
                type: metadata.type,
                data: payloadData,
                actorMemberId: metadata.actorMemberId
              ) else {
            return nil
        }
        let operation = TodoMutationOperation(
            id: id,
            familyId: familyId,
            actorUID: metadata.actorUID,
            payload: payload,
            createdAt: metadata.createdAt,
            state: metadata.state,
            attemptCount: metadata.attemptCount,
            lastErrorCode: metadata.lastErrorCode,
            updatedAt: metadata.updatedAt,
            actorMemberId: metadata.actorMemberId
        )
        return operation.isValidForPersistence ? operation : nil
    }

    nonisolated static func operations(
        from snapshot: QuerySnapshot,
        familyId: String
    ) -> [TodoMutationOperation] {
        snapshot.documents.compactMap {
            operationFromDocument(id: $0.documentID, familyId: familyId, data: $0.data())
        }.sorted(by: Self.operationPrecedes)
    }

    nonisolated private static func operationPrecedes(
        _ lhs: TodoMutationOperation,
        _ rhs: TodoMutationOperation
    ) -> Bool {
        lhs.createdAt == rhs.createdAt ? lhs.id < rhs.id : lhs.createdAt < rhs.createdAt
    }
}
