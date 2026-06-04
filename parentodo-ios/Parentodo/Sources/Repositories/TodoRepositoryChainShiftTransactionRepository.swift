import Foundation
import FirebaseAuth
import FirebaseCore
@preconcurrency import FirebaseFirestore

enum TodoRepositoryTransactionError: LocalizedError, Equatable {
    case missingAffectedTodo(String)
    case targetNotInTransactionScope(String)
    case retryExhausted(String)
    case conflictingUpdatedAt(String)

    var errorDescription: String? {
        switch self {
        case .missingAffectedTodo(let todoId):
            return "Unable to save the chain shift because Todo \(todoId) changed or no longer exists."
        case .targetNotInTransactionScope:
            return "Unable to save the chain shift because the selected Todo changed or no longer exists."
        case .retryExhausted:
            return "Unable to save the chain shift because the schedule changed at the same time. Please try again."
        case .conflictingUpdatedAt:
            return "Unable to save the chain shift because the schedule changed at the same time. Please try again."
        }
    }
}

enum TodoRepositoryChainShiftFailureInjection: Sendable {
    case afterTodoUpdatesBeforeActivity
    case retryExhaustedBeforeCommit
}

private final class TodoChainShiftTransactionResult: NSObject {
    let changed: [Todo]

    init(changed: [Todo]) {
        self.changed = changed
    }
}

private struct TodoChainShiftTransactionContext {
    let transactionTodoIds: [String]
    let todoRefs: [DocumentReference]
    let targetTodoId: String
    let offset: DateComponents
    let today: String
    let todosCollection: CollectionReference
    let actorMemberId: String
    let activitiesCollection: CollectionReference
    let failureInjection: TodoRepositoryChainShiftFailureInjection?
    let expectedUpdatedAtByTodoId: [String: Date]
}

private enum TodoChainShiftConflictMarker {
    static let domain = "TodoRepositoryChainShiftConflict"
    static let todoIdKey = "todo_id"
}

extension TodoRepository {
    func shiftTodosWithChainTransaction(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String,
        expectedUpdatedAtByTodoId: [String: Date] = [:]
    ) async throws -> [Todo] {
        try validateActorMemberId(actorMemberId)
        try ScheduleShiftService.validateShiftOffset(offset)
        markMutationPersistenceStartedForTesting()

        let transactionTodoIds = normalizedTransactionTodoIds(affectedTodoIds, targetTodoId: targetTodoId)
        let familyRef = db.collection("family").document(familyId)
        let todosCollection = familyRef.collection("todos")
        let activitiesCollection = familyRef.collection("activities")
        let todoRefs = transactionTodoIds.map { todosCollection.document($0) }
        let failureInjection = chainShiftFailureInjection
        if failureInjection == nil && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            return try await shiftTodosWithChainCallable(
                familyId: familyId,
                targetTodoId: targetTodoId,
                transactionTodoIds: transactionTodoIds,
                offset: offset,
                actorMemberId: actorMemberId,
                today: today,
                expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
            )
        }

        do {
            let context = TodoChainShiftTransactionContext(
                transactionTodoIds: transactionTodoIds,
                todoRefs: todoRefs,
                targetTodoId: targetTodoId,
                offset: offset,
                today: today,
                todosCollection: todosCollection,
                actorMemberId: actorMemberId,
                activitiesCollection: activitiesCollection,
                failureInjection: failureInjection,
                expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
            )
            nonisolated(unsafe) let transactionBlock = Self.makeChainShiftTransactionBlock(context)
            let result = try await db.runTransaction(transactionBlock)
            return (result as? TodoChainShiftTransactionResult)?.changed ?? []
        } catch let error as NSError where isChainShiftConflictError(error) {
            try await recordChainShiftConflictActivity(
                activitiesCollection: activitiesCollection,
                actorMemberId: actorMemberId,
                targetTodoIds: transactionTodoIds
            )
            throw TodoRepositoryTransactionError.conflictingUpdatedAt(
                error.userInfo[TodoChainShiftConflictMarker.todoIdKey] as? String ?? targetTodoId
            )
        } catch let error as NSError where isRetryExhaustedTransactionError(error) {
            throw TodoRepositoryTransactionError.retryExhausted(error.localizedDescription)
        }
    }

    private func shiftTodosWithChainCallable(
        familyId: String,
        targetTodoId: String,
        transactionTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [Todo] {
        let familyRef = db.collection("family").document(familyId)
        var snapshots: [Todo] = []
        for todoId in transactionTodoIds {
            let doc = try await familyRef.collection("todos").document(todoId).getDocument(source: .server)
            if doc.exists, let data = doc.data(),
               let todo = TodoRepository.todoFromTransactionData(id: todoId, data: data) {
                snapshots.append(todo)
            }
        }
        snapshots.sort { $0.sortOrder < $1.sortOrder }
        guard snapshots.count == transactionTodoIds.count else {
            let foundIds = Set(snapshots.map(\.id))
            let missing = transactionTodoIds.first { !foundIds.contains($0) } ?? targetTodoId
            throw TodoRepositoryTransactionError.missingAffectedTodo(missing)
        }
        guard let target = snapshots.first(where: { $0.id == targetTodoId }) else {
            throw TodoRepositoryTransactionError.targetNotInTransactionScope(targetTodoId)
        }
        let changed = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: snapshots,
            offset: offset,
            today: today
        )
        guard !changed.isEmpty else { return [] }
        let updates = changed.map { todo in
            [
                "id": todo.id,
                "expected_updated_at": expectedUpdatedAtByTodoId[todo.id].map(Self.isoTimestampString) ?? NSNull(),
                "fields": Self.jsonValue(chainShiftFields(for: todo, actorMemberId: actorMemberId))
            ] as [String: Any]
        }
        try await callCommitChainShift(
            familyId: familyRef.documentID,
            actorMemberId: actorMemberId,
            updates: updates
        )
        return changed.map { Self.todoWithAuditForTransaction($0, updatedBy: actorMemberId) }
    }

    private func callCommitChainShift(
        familyId: String,
        actorMemberId: String,
        updates: [[String: Any]]
    ) async throws {
        let endpoint = try Self.commitChainShiftEndpoint()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try await Self.currentIDToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let payload: [String: Any] = [
            "data": [
                "databaseId": UserRepository.databaseName,
                "familyId": familyId,
                "actorMemberId": actorMemberId,
                "updates": updates
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        if (200..<300).contains(http.statusCode),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           json["error"] == nil {
            return
        }
        throw Self.chainShiftCallableError(from: data, statusCode: http.statusCode, fallbackTodoId: updates.first?["id"] as? String)
    }

    private static func currentIDToken() async throws -> String? {
        guard let user = Auth.auth().currentUser else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            user.getIDToken { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: token)
                }
            }
        }
    }

    private static func commitChainShiftEndpoint() throws -> URL {
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let urlString: String
        if UserRepository.useEmulators {
            urlString = "http://127.0.0.1:5001/\(projectID)/us-central1/commitChainShift"
        } else {
            urlString = "https://us-central1-\(projectID).cloudfunctions.net/commitChainShift"
        }
        guard let url = URL(string: urlString) else {
            throw TodoRepositoryTransactionError.retryExhausted("Invalid Cloud Function endpoint.")
        }
        return url
    }

    private static func chainShiftCallableError(from data: Data, statusCode: Int, fallbackTodoId: String?) -> Error {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        let details = error?["details"] as? [String: Any]
        if statusCode == 401 || error?["status"] as? String == "UNAUTHENTICATED"
            || error?["status"] as? String == "PERMISSION_DENIED" {
            return NSError(
                domain: "TodoRepositoryCommitChainShift",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Unable to save the chain shift because your family permissions changed."]
            )
        }
        if let reason = details?["reason"] as? String, reason == "stale_updated_at" || reason == "min_interval" {
            let todoId = ((details?["activity"] as? [String: Any])?["target_todo_ids"] as? [String])?.first
            return TodoRepositoryTransactionError.conflictingUpdatedAt(todoId ?? fallbackTodoId ?? "")
        }
        return TodoRepositoryTransactionError.retryExhausted(
            (error?["message"] as? String) ?? "Cloud Function commit failed."
        )
    }

    private static func isoTimestampString(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func jsonValue(_ value: Any) -> Any {
        switch value {
        case let timestamp as Timestamp:
            return isoTimestampString(timestamp.dateValue())
        case let fieldValue as FieldValue where "\(fieldValue)".contains("FIRServerTimestampFieldValue"):
            return isoTimestampString(Date())
        case _ as FieldValue:
            return isoTimestampString(Date())
        case let date as Date:
            return isoTimestampString(date)
        case let dict as [String: Any]:
            return dict.mapValues(jsonValue)
        case let array as [Any]:
            return array.map(jsonValue)
        default:
            return value
        }
    }

    nonisolated private static func makeChainShiftTransactionBlock(
        _ context: TodoChainShiftTransactionContext
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                let latestTodos = try zip(context.transactionTodoIds, context.todoRefs).map { todoId, todoRef -> Todo in
                    let snapshot = try transaction.getDocument(todoRef)
                    guard snapshot.exists,
                          let data = snapshot.data(),
                          let todo = TodoRepository.todoFromTransactionData(id: todoId, data: data) else {
                        throw TodoRepositoryTransactionError.missingAffectedTodo(todoId)
                    }
                    return todo
                }

                guard let latestTarget = latestTodos.first(where: { $0.id == context.targetTodoId }) else {
                    throw TodoRepositoryTransactionError.targetNotInTransactionScope(context.targetTodoId)
                }

                try TodoRepository.validateChainShiftUpdatedAtPreconditionsForTransaction(
                    latestTodos,
                    expectedUpdatedAtByTodoId: context.expectedUpdatedAtByTodoId
                )

                let changed = try ScheduleShiftService.shiftWithChain(
                    target: latestTarget,
                    allTodos: latestTodos,
                    offset: context.offset,
                    today: context.today
                )
                guard !changed.isEmpty else { return TodoChainShiftTransactionResult(changed: []) }

                let beforeById = Dictionary(uniqueKeysWithValues: latestTodos.map { ($0.id, $0) })
                let changedWithAudit = changed.map {
                    TodoRepository.todoWithAuditForTransaction($0, updatedBy: context.actorMemberId)
                }
                for todo in changed {
                    transaction.updateData(
                        TodoRepository.chainShiftFieldsForTransaction(for: todo, actorMemberId: context.actorMemberId),
                        forDocument: context.todosCollection.document(todo.id)
                    )
                }

                try TodoRepository.throwInjectedChainShiftFailureIfNeededForTransaction(context.failureInjection)

                transaction.setData(
                    TodoRepository.chainShiftActivityDataForTransaction(
                        actorMemberId: context.actorMemberId,
                        before: changed.compactMap { beforeById[$0.id] },
                        after: changedWithAudit
                    ),
                    forDocument: context.activitiesCollection.document()
                )
                return TodoChainShiftTransactionResult(changed: changedWithAudit)
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    nonisolated private func normalizedTransactionTodoIds(_ todoIds: [String], targetTodoId: String) -> [String] {
        Array(Set(todoIds + [targetTodoId])).sorted()
    }

    nonisolated func chainShiftFields(for todo: Todo, actorMemberId: String) -> [String: Any] {
        Self.chainShiftFieldsForTransaction(for: todo, actorMemberId: actorMemberId)
    }

    nonisolated static func chainShiftFieldsForTransaction(for todo: Todo, actorMemberId: String) -> [String: Any] {
        [
            "window_start": todo.windowStart,
            "window_end": todo.windowEnd,
            "sort_order": todo.sortOrder,
            "shift_intent": encodeShiftIntentForTransaction(todo.shiftIntent ?? .none),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]
    }

    nonisolated static func todoWithAuditForTransaction(_ todo: Todo, updatedBy: String) -> Todo {
        var audited = todo
        audited.updatedBy = updatedBy
        return audited
    }

    nonisolated func chainShiftActivityData(
        actorMemberId: String,
        before: [Todo],
        after: [Todo]
    ) -> [String: Any] {
        Self.chainShiftActivityDataForTransaction(
            actorMemberId: actorMemberId,
            before: before,
            after: after
        )
    }

    nonisolated static func chainShiftActivityDataForTransaction(
        actorMemberId: String,
        before: [Todo],
        after: [Todo]
    ) -> [String: Any] {
        activityDataForTransaction(
            action: .todoShifted,
            actorMemberId: actorMemberId,
            before: before,
            after: after
        )
    }

    nonisolated static func chainShiftConflictActivityDataForTransaction(
        actorMemberId: String,
        targetTodoIds: [String]
    ) -> [String: Any] {
        [
            "created_by": actorMemberId,
            "action": TodoActivityAction.chainShiftConflict.rawValue,
            "target_todo_ids": Array(Set(targetTodoIds)).sorted(),
            "before_snapshot": [],
            "after_snapshot": [],
            "created_at": FieldValue.serverTimestamp(),
            "previous_status": NSNull()
        ]
    }

    nonisolated static func validateChainShiftUpdatedAtPreconditionsForTransaction(
        _ latestTodos: [Todo],
        expectedUpdatedAtByTodoId: [String: Date]
    ) throws {
        guard !expectedUpdatedAtByTodoId.isEmpty else { return }
        for todo in latestTodos {
            guard let expected = expectedUpdatedAtByTodoId[todo.id],
                  let actual = todo.updatedAt else { continue }
            if actual != expected {
                throw NSError(
                    domain: TodoChainShiftConflictMarker.domain,
                    code: 1,
                    userInfo: [
                        TodoChainShiftConflictMarker.todoIdKey: todo.id,
                        NSLocalizedDescriptionKey: "Todo \(todo.id) changed during chain shift."
                    ]
                )
            }
        }
    }

    nonisolated private func isRetryExhaustedTransactionError(_ error: NSError) -> Bool {
        error.domain == FirestoreErrorDomain && error.code == 10
    }

    nonisolated private func isChainShiftConflictError(_ error: NSError) -> Bool {
        error.domain == TodoChainShiftConflictMarker.domain
    }

    private func recordChainShiftConflictActivity(
        activitiesCollection: CollectionReference,
        actorMemberId: String,
        targetTodoIds: [String]
    ) async throws {
        try await activitiesCollection.document().setData(
            Self.chainShiftConflictActivityDataForTransaction(
                actorMemberId: actorMemberId,
                targetTodoIds: targetTodoIds
            )
        )
    }

    nonisolated static func throwInjectedChainShiftFailureIfNeededForTransaction(
        _ failureInjection: TodoRepositoryChainShiftFailureInjection?
    ) throws {
        switch failureInjection {
        case .afterTodoUpdatesBeforeActivity:
            throw NSError(
                domain: "TodoRepositoryChainShiftFailureInjection",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Injected chain-shift transaction failure."]
            )
        case .retryExhaustedBeforeCommit:
            throw NSError(
                domain: FirestoreErrorDomain,
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "Injected chain-shift retry exhaustion."]
            )
        case nil:
            return
        }
    }
}
