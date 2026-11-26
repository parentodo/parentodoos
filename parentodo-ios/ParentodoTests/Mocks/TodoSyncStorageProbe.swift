import Foundation
@testable import Parentodo

/// Wraps a sync storage and lets a test own two steps: the op doc write and an op's ack transaction. Every other
/// call goes to `base` (Firestore on the emulator, or a `FakeTodoSyncStorage` in a unit test).
@MainActor
final class TodoSyncStorageProbe: TodoSyncStorage {
    let base: any TodoSyncStorage
    /// When set, receives each op doc write instead of `base`.
    var onWriteOperation: ((TodoMutationOperation) -> Void)?
    /// When set, runs instead of each op's ack transaction; what it throws is the ack transaction's error.
    var onAcknowledgement: ((_ operationId: String) async throws -> Void)?

    init(base: any TodoSyncStorage) {
        self.base = base
    }

    func writeOperation(_ operation: TodoMutationOperation) {
        if let onWriteOperation {
            onWriteOperation(operation)
        } else {
            base.writeOperation(operation)
        }
    }

    func cachedOperations(familyId: String) async -> [TodoMutationOperation] {
        await base.cachedOperations(familyId: familyId)
    }

    func cachedTodoUpdatedAt(familyId: String, todoId: String) async throws -> Date {
        try await base.cachedTodoUpdatedAt(familyId: familyId, todoId: todoId)
    }

    func runTransaction(_ body: @escaping TodoSyncTransactionBody, kind: TodoSyncTransactionKind) async throws {
        if case .acknowledgement(let operationId) = kind, let onAcknowledgement {
            try await onAcknowledgement(operationId)
            return
        }
        try await base.runTransaction(body, kind: kind)
    }

    func listenTodos(
        familyId: String,
        onChange: @MainActor @escaping ([(id: String, data: [String: Any])]) -> Void,
        onError: @MainActor @escaping (String) -> Void
    ) -> ListenerHandle {
        base.listenTodos(familyId: familyId, onChange: onChange, onError: onError)
    }

    func listenOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        base.listenOperations(familyId: familyId, onChange: onChange)
    }
}

extension TodoRepository {
    /// The probe over this repository's sync storage, installed on first use. A unit test sets
    /// `syncStorage = FakeTodoSyncStorage()` first so the probe never reaches Firestore.
    var syncStorageProbe: TodoSyncStorageProbe {
        if let probe = syncStorage as? TodoSyncStorageProbe { return probe }
        let probe = TodoSyncStorageProbe(base: syncStorage)
        syncStorage = probe
        return probe
    }
}
