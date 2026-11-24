import Foundation
@preconcurrency import FirebaseFirestore

extension TodoRepository {
    func persistOperationFailure(
        _ error: Error,
        operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationTerminalMapping {
        let code = Self.operationErrorCode(for: error)
        // Signing out mid-drain must not burn the write; keep it for the next session.
        guard code != .unauthenticated else { return .remainQueued(code) }
        let mapping = TodoMutationTerminalMapper.map(code)
        let operationRef = db.collection("family").document(familyId)
            .collection("operations").document(operation.id)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction(
                Self.makeOperationFailureTransactionBlock(
                    operationRef: operationRef,
                    familyId: familyId,
                    mapping: mapping
                ),
                completion: { _, transactionError in
                    if let transactionError {
                        continuation.resume(throwing: transactionError)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            )
        }
        if case .reject = mapping, operation.type == .guideCreate {
            recordGuideEndedNotice(
                for: operation, familyId: familyId, outcome: Self.guideAddOutcome(rejectedBy: error)
            )
        }
        return mapping
    }

    nonisolated private static func makeOperationFailureTransactionBlock(
        operationRef: DocumentReference,
        familyId: String,
        mapping: TodoMutationTerminalMapping
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [operationRef, familyId, mapping] transaction, errorPointer in
            do {
                let snapshot = try transaction.getDocument(operationRef)
                guard let current = operationFromDocument(
                    id: snapshot.documentID,
                    familyId: familyId,
                    data: snapshot.data()
                ), current.state == .queued else {
                    return nil
                }
                transaction.updateData(
                    operationFailureUpdate(mapping: mapping, current: current),
                    forDocument: operationRef
                )
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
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
        case .stale: return .stale
        case .scheduleInPast: return .scheduleInPast
        case .schema: return .schema
        case .permissionDenied: return .permissionDenied
        case .notFound: return .notFound
        case .server: return .server
        }
    }
}
