import Foundation
@preconcurrency import FirebaseFirestore

extension TodoRepository {
    func persistOperationFailure(
        _ error: Error,
        operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationTerminalMapping {
        let code = Self.operationErrorCode(for: error)
        let mapping = TodoMutationTerminalMapper.map(code)
        let operationRef = db.collection("family").document(familyId)
            .collection("operations").document(operation.id)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction({ transaction, errorPointer in
                do {
                    let snapshot = try transaction.getDocument(operationRef)
                    guard let current = Self.operationFromDocument(
                        id: snapshot.documentID,
                        familyId: familyId,
                        data: snapshot.data()
                    ), current.state == .queued else {
                        return nil
                    }
                    transaction.updateData(
                        Self.operationFailureUpdate(mapping: mapping, current: current),
                        forDocument: operationRef
                    )
                } catch {
                    errorPointer?.pointee = error as NSError
                }
                return nil
            }, completion: { _, transactionError in
                if let transactionError {
                    continuation.resume(throwing: transactionError)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
        return mapping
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

    nonisolated private static func operationErrorCode(for error: Error) -> TodoMutationErrorCode {
        guard let lifecycleError = error as? TodoLifecycleAPIError else { return .network }
        switch lifecycleError {
        case .unauthenticated: return .unauthenticated
        case .invalidRequest: return .invalidRequest
        case .network: return .network
        case .stale: return .stale
        case .schema: return .schema
        case .permissionDenied: return .permissionDenied
        case .notFound: return .notFound
        case .server: return .server
        }
    }
}
