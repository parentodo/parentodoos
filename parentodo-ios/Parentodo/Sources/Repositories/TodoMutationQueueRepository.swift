import Foundation
@preconcurrency import FirebaseFirestore

enum TodoListenerProjection: Sendable, Equatable {
    case todos
    case guideSubscriptions
}

enum TodoListenerEvent: Sendable {
    case failed(projection: TodoListenerProjection, message: String)
    case recovered(projection: TodoListenerProjection)
}

/// Bridge for existing lifecycle endpoints. Each endpoint must treat an
/// operation ID as its idempotency key before it is used for a non-Guide drain.
@MainActor
protocol TodoServerMutationAPI: Sendable {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
}

enum TodoRepositoryMutationError: Error, Sendable {
    case storeUnavailable
    case operationUnavailable
    case invalidPayload
    case unsupportedServerAuthoritativeMutation
}

@MainActor
protocol TodoRepositoryProtocol: Sendable {
    /// Preserved source-compatible entry point. It creates a queued Firestore
    /// operation and returns before server acknowledgement.
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws
    func queueGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws -> TodoGuideCreateProjection
    func loadOperations(familyId: String) async throws -> [TodoMutationOperation]
    func listenToOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle?
    func drainOperations(familyId: String) async

    func fetchTodos(familyId: String) async throws -> [Todo]
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo]
    func fetchActivityFeed(familyId: String, startDate: Date, endDate: Date, limit: Int) async throws -> [TodoActivity]
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) async throws
    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws
    func shiftTodosWithChainCommitted(
        familyId: String,
        payload: TodoScheduleShiftPayload
    ) async throws -> [Todo]
    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle?
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle?
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo]
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws
    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws

}

@MainActor
extension TodoRepository {
    func queueGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws -> TodoGuideCreateProjection {
        try TodoCreateMutationValidator.validateGuideCreate(familyId: familyId, guide: guide, memberId: memberId)
        try validateActorMemberId(actorMemberId)
        guard let actorUID = operationActorUIDProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !actorUID.isEmpty else {
            throw TodoRepositoryMutationError.operationUnavailable
        }

        let guidePayload = try guideCreatePayload(guide: guide, memberId: memberId, anchorDate: anchorDate)
        let operation = TodoMutationOperation.guideCreate(
            familyId: familyId,
            actorUID: actorUID,
            actorMemberId: actorMemberId,
            payload: guidePayload
        )
        guard operation.isValidForPersistence else {
            throw TodoRepositoryMutationError.invalidPayload
        }

        // `setData` queues into Firestore's persistent local cache without a
        // server completion callback, so offline creation returns immediately.
        operationReference(familyId: familyId, operationID: operation.id).setData(
            Self.operationDocumentData(operation),
            completion: nil
        )
        return TodoGuideCreateProjection(operation: operation, guideCreate: guidePayload)
    }

    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws {
        _ = try await queueGuideCreate(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: anchorDate,
            actorMemberId: actorMemberId
        )
    }

    func loadOperations(familyId: String) async throws -> [TodoMutationOperation] {
        let query = db.collection("family").document(familyId).collection("operations")
        do {
            let snapshot = try await query.getDocuments(source: .cache)
            return Self.operations(from: snapshot, familyId: familyId)
        } catch {
            // No local cache is an empty local projection. The listener remains
            // responsible for eventual server-backed refresh.
            return []
        }
    }

    func listenToOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        let registration = db.collection("family").document(familyId).collection("operations")
            .addSnapshotListener { snapshot, error in
                if let error {
                    CrashLogger.log("[TodoRepo] operation listener error: \(error)")
                    return
                }
                guard let snapshot else { return }
                let operations = Self.operations(from: snapshot, familyId: familyId)
                Task { @MainActor in onChange(operations) }
            }
        return FirestoreListenerHandle(registration)
    }

    func drainOperations(familyId: String) async {
        guard beginOperationDrain(familyId: familyId) else { return }
        defer { finishOperationDrain(familyId: familyId) }

        let operations: [TodoMutationOperation]
        do {
            operations = try await loadOperations(familyId: familyId)
        } catch {
            CrashLogger.recordError(error, context: ["phase": "operation-load"])
            return
        }

        for operation in operations where operation.state == .queued {
            guard await drainQueuedOperation(operation, familyId: familyId) else { return }
        }
    }

    func enqueue(_ operation: TodoMutationOperation) throws {
        guard operation.isValidForPersistence else {
            throw TodoRepositoryMutationError.invalidPayload
        }
        if let operationEnqueueOverride {
            try operationEnqueueOverride(operation)
            return
        }
        operationReference(familyId: operation.familyId, operationID: operation.id)
            .setData(Self.operationDocumentData(operation))
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        try await drainServerOperation(operation, familyId: operation.familyId)
    }

    private func drainQueuedOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async -> Bool {
        do {
            try await performQueuedOperation(operation, familyId: familyId)
            return true
        } catch {
            return await persistDrainFailure(error, operation: operation, familyId: familyId)
        }
    }

    private func performQueuedOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws {
        switch operation.type {
        case .guideCreate:
            try await drainGuideCreate(operation, familyId: familyId)
        default:
            _ = try await drainServerOperation(operation, familyId: familyId)
        }
    }

    private func persistDrainFailure(
        _ error: Error,
        operation: TodoMutationOperation,
        familyId: String
    ) async -> Bool {
        do {
            let mapping = try await persistOperationFailure(
                error,
                operation: operation,
                familyId: familyId
            )
            if case .remainQueued = mapping { return false }
            return true
        } catch {
            CrashLogger.log("[TodoRepo] operation drain deferred: \(error)")
            return false
        }
    }

    private func drainGuideCreate(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let operationRef = familyRef.collection("operations").document(operation.id)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction(
                Self.makeGuideOperationTransactionBlock(operationRef: operationRef, familyRef: familyRef),
                completion: { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            )
        }
    }

    private func drainServerOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationResult {
        guard let serverMutationAPI else {
            throw TodoRepositoryMutationError.unsupportedServerAuthoritativeMutation
        }
        let result = try await serverMutationAPI.apply(operation)
        if let operationAcknowledgementOverride {
            try await operationAcknowledgementOverride(operation)
            return result
        }
        let operationRef = operationReference(familyId: familyId, operationID: operation.id)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction(
                Self.makeOperationAcknowledgementTransactionBlock(
                    operationRef: operationRef,
                    familyId: familyId
                ),
                completion: { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            )
        }
        return result
    }

    nonisolated private static func makeOperationAcknowledgementTransactionBlock(
        operationRef: DocumentReference,
        familyId: String
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { [operationRef, familyId] transaction, errorPointer in
            do {
                let snapshot = try transaction.getDocument(operationRef)
                guard let current = operationFromDocument(
                    id: snapshot.documentID,
                    familyId: familyId,
                    data: snapshot.data()
                ), current.state == .queued else {
                    return nil
                }
                transaction.updateData([
                    "state": TodoMutationState.acknowledged.rawValue,
                    "last_error_code": NSNull(),
                    "updated_at": FieldValue.serverTimestamp()
                ], forDocument: operationRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    private func operationReference(familyId: String, operationID: String) -> DocumentReference {
        db.collection("family").document(familyId).collection("operations").document(operationID)
    }

    private func beginOperationDrain(familyId: String) -> Bool {
        guard !operationDrainFamilies.contains(familyId) else { return false }
        operationDrainFamilies.insert(familyId)
        return true
    }

    private func finishOperationDrain(familyId: String) {
        operationDrainFamilies.remove(familyId)
    }
}
