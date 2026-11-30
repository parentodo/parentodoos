import Foundation
@preconcurrency import FirebaseFirestore

extension TodoRepository {
    /// LC5e: records an op this device ends itself; the drain skips it and Home alerts it once unless `alerted`.
    func endOperationLocally(
        _ operation: TodoMutationOperation,
        familyId: String,
        code: TodoMutationErrorCode,
        alerted: Bool
    ) {
        CrashLogger.log("[TodoRepo] operation ended on this device: \(operation.id) \(code.rawValue)")
        locallyEndedOperations.record(LocallyEndedOperation(
            familyId: familyId, operationId: operation.id, kind: operation.type.rawValue,
            code: code.rawValue, alerted: alerted
        ))
    }

    /// The Rules refused a write (Firestore permission-denied), or the API answered permission-denied.
    nonisolated static func isPermissionDenied(_ error: Error) -> Bool {
        if let lifecycle = error as? TodoLifecycleAPIError {
            return lifecycle == .permissionDenied || lifecycle == .membershipEnded
        }
        let nsError = error as NSError
        return nsError.domain == FirestoreErrorDomain && nsError.code == FirestoreErrorCode.permissionDenied.rawValue
    }

    func persistOperationFailure(
        _ error: Error,
        operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationTerminalMapping {
        let code = Self.operationErrorCode(for: error)
        // Signing out mid-drain must not burn the write; keep it for the next session.
        guard code != .unauthenticated else { return .remainQueued(code) }
        let mapping = TodoMutationTerminalMapper.map(code)
        let operationRef = TodoSyncDocumentPath.family(familyId)
            .collection("operations").document(operation.id)
        try await syncStorage.runTransaction(
            Self.makeOperationFailureTransactionBlock(
                operationRef: operationRef,
                familyId: familyId,
                mapping: mapping
            ),
            kind: .failure(operationId: operation.id)
        )
        if case .reject = mapping, operation.type == .guideCreate {
            recordGuideEndedNotice(
                for: operation, familyId: familyId, outcome: Self.guideAddOutcome(rejectedBy: error)
            )
        }
        return mapping
    }

    nonisolated private static func makeOperationFailureTransactionBlock(
        operationRef: TodoSyncDocumentPath,
        familyId: String,
        mapping: TodoMutationTerminalMapping
    ) -> TodoSyncTransactionBody {
        { [operationRef, familyId, mapping] transaction in
            let snapshot = try transaction.getDocument(operationRef)
            let current = operationFromDocument(
                id: snapshot.documentID,
                familyId: familyId,
                data: snapshot.data()
            )
            if case .write(let fields) = operationFailureDecision(current: current, mapping: mapping) {
                transaction.updateData(fields, forDocument: operationRef)
            }
        }
    }

    /// The failure guard: only a queued op doc records the failure.
    nonisolated static func operationFailureDecision(
        current: TodoMutationOperation?,
        mapping: TodoMutationTerminalMapping
    ) -> TodoOperationDocumentDecision {
        guard let current else { return .missing }
        guard current.state == .queued else { return .noop(current.state) }
        return .write(operationFailureUpdate(mapping: mapping, current: current))
    }

    nonisolated private static func operationFailureUpdate(
        mapping: TodoMutationTerminalMapping,
        current: TodoMutationOperation
    ) -> [String: Any] {
        switch mapping {
        case .remainQueued(let code):
            return [
                "state": TodoMutationState.queued.rawValue,
                "attempt_count": current.attemptCount + 1,
                "last_error_code": code.rawValue,
                "updated_at": FieldValue.serverTimestamp()
            ]
        case .reject(let code):
            return [
                "state": TodoMutationState.rejected.rawValue,
                "last_error_code": code.rawValue,
                "updated_at": FieldValue.serverTimestamp()
            ]
        }
    }

    nonisolated static func operationErrorCode(for error: Error) -> TodoMutationErrorCode {
        guard let lifecycleError = error as? TodoLifecycleAPIError else { return .network }
        switch lifecycleError {
        case .unauthenticated: return .unauthenticated
        case .invalidRequest, .activityTooLarge: return .invalidRequest
        case .network: return .network
        case .stale, .operationTerminal: return .stale
        case .scheduleInPast: return .scheduleInPast
        case .schema: return .schema
        case .permissionDenied, .membershipEnded: return .permissionDenied
        case .notFound: return .notFound
        case .server: return .server
        }
    }
}
