import Foundation
import FirebaseFirestore

/// The app's `TodoSyncStorage`: Firestore with its persistent local cache.
@MainActor
final class FirestoreTodoSyncStorage: TodoSyncStorage {
    private let db: Firestore

    init(db: Firestore) {
        self.db = db
    }

    func writeOperation(_ operation: TodoMutationOperation) {
        // `setData` queues into Firestore's persistent local cache without a
        // server completion callback, so offline creation returns immediately.
        db.collection("family").document(operation.familyId).collection("operations").document(operation.id)
            .setData(TodoRepository.operationDocumentData(operation), completion: nil)
    }

    func cachedOperations(familyId: String) async -> [TodoMutationOperation] {
        let query = db.collection("family").document(familyId).collection("operations")
        do {
            let snapshot = try await query.getDocuments(source: .cache)
            return TodoRepository.operations(from: snapshot, familyId: familyId)
        } catch {
            // No local cache is an empty local projection. The listener remains
            // responsible for eventual server-backed refresh.
            return []
        }
    }

    func cachedTodoUpdatedAt(familyId: String, todoId: String) async throws -> Date {
        let reference = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        let snapshot: DocumentSnapshot
        do {
            snapshot = try await reference.getDocument(source: .cache)
        } catch {
            snapshot = try await reference.getDocument()
        }
        guard let timestamp = snapshot.data()?["updated_at"] as? Timestamp else {
            throw TodoLifecycleAPIError.schema("Todo updated_at is unavailable in the local revision cache")
        }
        return TodoMutationTimestampRepository.revisionDate(timestamp)
    }

    func runTransaction(_ body: @escaping TodoSyncTransactionBody, kind: TodoSyncTransactionKind) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction(
                Self.makeTransactionBlock(db: db, body: body),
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

    nonisolated private static func makeTransactionBlock(
        db: Firestore,
        body: @escaping TodoSyncTransactionBody
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [db, body] transaction, errorPointer in
            do {
                try body(FirestoreTodoSyncTransaction(db: db, transaction: transaction))
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    func listenTodos(
        familyId: String,
        onChange: @MainActor @escaping ([(id: String, data: [String: Any])]) -> Void,
        onError: @MainActor @escaping (String) -> Void
    ) -> ListenerHandle {
        let registration = db.collection("family").document(familyId).collection("todos")
            .addSnapshotListener { snapshot, error in
                if let error {
                    CrashLogger.log("[TodoRepo] listener error: \(error)")
                    let message = error.localizedDescription
                    Task { @MainActor in onError(message) }
                    return
                }
                guard let snapshot else { return }
                let rows = snapshot.documents.map { ($0.documentID, $0.data()) }
                Task { @MainActor in onChange(rows) }
            }
        return FirestoreListenerHandle(registration)
    }

    func listenOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        let delivery = OperationListenerDelivery()
        let registration = db.collection("family").document(familyId).collection("operations")
            .addSnapshotListener { snapshot, error in
                if let error {
                    CrashLogger.log("[TodoRepo] operation listener error: \(error)")
                    return
                }
                guard let snapshot else { return }
                let operations = TodoRepository.operations(from: snapshot, familyId: familyId)
                delivery.enqueue(operations, onChange: onChange)
            }
        return OperationListenerHandle(registration: registration, delivery: delivery)
    }
}

private struct FirestoreTodoSyncTransaction: TodoSyncTransaction {
    let db: Firestore
    let transaction: Transaction

    func getDocument(_ path: TodoSyncDocumentPath) throws -> TodoSyncDocumentSnapshot {
        let snapshot = try transaction.getDocument(db.document(path.path))
        return TodoSyncDocumentSnapshot(documentID: snapshot.documentID, data: snapshot.data())
    }

    func setData(_ data: [String: Any], forDocument path: TodoSyncDocumentPath) {
        transaction.setData(data, forDocument: db.document(path.path))
    }

    func updateData(_ fields: [String: Any], forDocument path: TodoSyncDocumentPath) {
        transaction.updateData(fields, forDocument: db.document(path.path))
    }
}
