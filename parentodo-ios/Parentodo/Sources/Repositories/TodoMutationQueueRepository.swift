import Foundation
import os
@preconcurrency import FirebaseFirestore

enum TodoRepositoryMutationError: Error, Sendable {
    case storeUnavailable
    case operationUnavailable
    case invalidPayload
    case unsupportedServerAuthoritativeMutation
}

/// A retryable replay failure whose intent is still queued for the drain. The
/// caller must surface the pending retry instead of a lost change.
struct TodoMutationQueuedForRetry: LocalizedError, CustomStringConvertible, Sendable {
    var errorDescription: String? {
        AppStrings.common(
            "app.error.queued_retry",
            defaultValue: "This change could not be applied yet. It is saved and will retry automatically."
        )
    }

    var description: String { errorDescription ?? "" }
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
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn: String?
    ) async throws
    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func updateCustomTodoDetails(
        familyId: String,
        todoId: String,
        title: String,
        memo: String?,
        actorMemberId: String
    ) async throws
    func updateCustomTodoDetails(_ edit: TodoDetailsEdit) async throws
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
    func fetchMembersFromServer(familyId: String) async throws -> [FamilyMemberInfo]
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

        let guidePayload = try Self.guideCreatePayload(guide: guide, memberId: memberId, anchorDate: anchorDate)
        let operation = TodoMutationOperation.guideCreate(
            familyId: familyId,
            actorUID: actorUID,
            actorMemberId: actorMemberId,
            payload: guidePayload,
            createdAt: clock()
        )
        guard operation.isValidForPersistence else {
            throw TodoRepositoryMutationError.invalidPayload
        }

        syncStorage.writeOperation(operation)
        scheduleDrain(familyId: familyId)
        return TodoGuideCreateProjection(operation: operation, guideCreate: guidePayload)
    }

    func loadOperations(familyId: String) async throws -> [TodoMutationOperation] {
        await syncStorage.cachedOperations(familyId: familyId)
    }

    func listenToOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        syncStorage.listenOperations(familyId: familyId, onChange: onChange)
    }

    func drainOperations(familyId: String) async {
        guard beginOperationDrain(familyId: familyId) else { return }
        defer { finishOperationDrain(familyId: familyId) }
        var confirmedOperationIDs: Set<String> = []

        repeat {
            let operations: [TodoMutationOperation]
            do {
                operations = try await loadOperations(familyId: familyId)
            } catch {
                CrashLogger.record(DiagnosticEvent(error: error, context: ["phase": "operation-load"]))
                return
            }

            let actorUID = operationActorUIDProvider()?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for operation in operations where operation.state == .queued
                && operation.actorUID == actorUID && !confirmedOperationIDs.contains(operation.id)
                && !locallyEndedOperations.contains(familyId: familyId, operationId: operation.id) {
                guard await drainQueuedOperation(operation, familyId: familyId) else {
                    operationDrainFamilies.insert(pendingOperationDrainKey(familyId: familyId))
                    return
                }
                confirmedOperationIDs.insert(operation.id)
            }
        } while consumePendingOperationDrain(familyId: familyId)
        operationDrainRetryAttempts.removeValue(forKey: familyId)
    }

    func enqueue(_ operation: TodoMutationOperation) throws {
        guard operation.isValidForPersistence else {
            throw TodoRepositoryMutationError.invalidPayload
        }
        syncStorage.writeOperation(operation)
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        let receipt = try await drainServerOperation(operation, familyId: operation.familyId)
        if receipt.acknowledgement == .deferred {
            operationDrainFamilies.insert(pendingOperationDrainKey(familyId: operation.familyId))
            scheduleOperationDrainRetry(familyId: operation.familyId)
        }
        return receipt.result
    }

    private func drainQueuedOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async -> Bool {
        do {
            return try await performQueuedOperation(operation, familyId: familyId)
        } catch {
            return await persistDrainFailure(error, operation: operation, familyId: familyId)
        }
    }

    private func performQueuedOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> Bool {
        switch operation.type {
        case .guideCreate:
            try await drainGuideCreate(operation, familyId: familyId)
            return true
        default:
            let receipt = try await drainServerOperation(operation, familyId: familyId)
            return receipt.acknowledgement == .confirmed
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
        } catch let writeError {
            // LC5e (review sync-d-d7): a terminal result whose rejection write the Rules deny (an inactive parent)
            // ends here, on the device; otherwise the drain would re-send the op forever.
            let code = Self.operationErrorCode(for: error)
            if !code.isRetryable, code != .unauthenticated, Self.isPermissionDenied(writeError) {
                endOperationLocally(operation, familyId: familyId, code: code, alerted: false)
                return true
            }
            CrashLogger.log("[TodoRepo] operation drain deferred: \(writeError)")
            return false
        }
    }

    private func drainGuideCreate(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws {
        let familyRef = TodoSyncDocumentPath.family(familyId)
        let operationRef = familyRef.collection("operations").document(operation.id)
        let today = operationDrainDate().isoDateString
        let addedNothing = OSAllocatedUnfairLock(initialState: false)
        try await syncStorage.runTransaction(
            Self.makeGuideOperationTransactionBlock(
                operationRef: operationRef, familyRef: familyRef, today: today, addedNothing: addedNothing
            ),
            kind: .guideCreate(operationId: operation.id)
        )
        if addedNothing.withLock({ $0 }) { recordGuideEndedNotice(for: operation, familyId: familyId) }
    }

    private func drainServerOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationReplayReceipt {
        if operation.type == .customTodoCreate {
            let result = try await drainCustomTodoCreate(operation, familyId: familyId)
            return TodoMutationReplayReceipt(result: result, acknowledgement: .confirmed)
        }
        return try await drainResolvedServerOperation(operation, familyId: familyId)
    }

    private func drainResolvedServerOperation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationReplayReceipt {
        let result: TodoMutationResult
        if let clientResult = try await clientLifecycleMutation(operation, familyId: familyId) {
            result = clientResult
        } else {
            guard let serverMutationAPI else {
                throw TodoRepositoryMutationError.unsupportedServerAuthoritativeMutation
            }
            result = try await serverMutationAPI.apply(operation)
        }
        do {
            let operationRef = TodoSyncDocumentPath.family(familyId)
                .collection("operations").document(operation.id)
            try await syncStorage.runTransaction(
                Self.makeOperationAcknowledgementTransactionBlock(
                    operationRef: operationRef,
                    familyId: familyId
                ),
                kind: .acknowledgement(operationId: operation.id)
            )
            return TodoMutationReplayReceipt(result: result, acknowledgement: .confirmed)
        } catch {
            // The server has committed. Keep the operation queued for idempotent
            // replay rather than reporting the committed mutation as a failure.
            CrashLogger.log("[TodoRepo] committed operation acknowledgement deferred: \(error)")
            return TodoMutationReplayReceipt(result: result, acknowledgement: .deferred)
        }
    }

}
