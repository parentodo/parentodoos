import Foundation

/// The persistence the sync path goes through: op docs in the device cache, the cached Todo revision a new op
/// carries, the transactions that write Todos and op docs, and the Todo and op listeners. TodoRepository reaches
/// Firestore only through this protocol for those steps, so a test can put a fake device cache and server under
/// the real repository and store. `FirestoreTodoSyncStorage` is the app's conformer.
@MainActor
protocol TodoSyncStorage: AnyObject {
    /// Queues the op doc write in the device cache and returns without waiting for the server.
    func writeOperation(_ operation: TodoMutationOperation)
    /// The family's op docs in the device cache, in drain order. A missing cache reads as empty.
    func cachedOperations(familyId: String) async -> [TodoMutationOperation]
    /// The Todo's `updated_at` from the device cache, or from the server when the cache has no copy.
    func cachedTodoUpdatedAt(familyId: String, todoId: String) async throws -> Date
    /// Runs `body` as one transaction: every read before any write, all writes or none.
    func runTransaction(_ body: @escaping TodoSyncTransactionBody, kind: TodoSyncTransactionKind) async throws
    func listenTodos(
        familyId: String,
        onChange: @MainActor @escaping ([(id: String, data: [String: Any])]) -> Void,
        onError: @MainActor @escaping (String) -> Void
    ) -> ListenerHandle
    func listenOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle?
}

/// Which sync step a transaction is and the op it runs for, so a test storage can hold or fail one step of one op
/// and let the others run.
enum TodoSyncTransactionKind: Sendable, Equatable {
    case clientLifecycle(operationId: String)
    case acknowledgement(operationId: String)
    case failure(operationId: String)
    case guideCreate(operationId: String)
    case customTodoCreate(operationId: String)
}

/// A transaction body. It is built by a `nonisolated static` factory from captured values only, because the
/// Firestore conformer runs it on the SDK's transaction queue.
typealias TodoSyncTransactionBody = @Sendable (any TodoSyncTransaction) throws -> Void

/// The calls a transaction body makes, with Firestore's names so the bodies read as before.
protocol TodoSyncTransaction {
    func getDocument(_ path: TodoSyncDocumentPath) throws -> TodoSyncDocumentSnapshot
    func setData(_ data: [String: Any], forDocument path: TodoSyncDocumentPath)
    func updateData(_ fields: [String: Any], forDocument path: TodoSyncDocumentPath)
}

/// A Firestore document path such as `family/f1/operations/op1`.
struct TodoSyncDocumentPath: Hashable, Sendable {
    let path: String

    static func family(_ familyId: String) -> Self {
        Self(path: "family/\(familyId)")
    }

    var documentID: String {
        path.split(separator: "/").last.map(String.init) ?? ""
    }

    func collection(_ name: String) -> TodoSyncCollectionPath {
        TodoSyncCollectionPath(path: "\(path)/\(name)")
    }
}

struct TodoSyncCollectionPath: Hashable, Sendable {
    let path: String

    func document(_ documentID: String) -> TodoSyncDocumentPath {
        TodoSyncDocumentPath(path: "\(path)/\(documentID)")
    }
}

/// A document read inside a transaction. A missing document has no data.
struct TodoSyncDocumentSnapshot {
    let documentID: String
    private let fields: [String: Any]?

    init(documentID: String, data: [String: Any]?) {
        self.documentID = documentID
        self.fields = data
    }

    var exists: Bool { fields != nil }

    func data() -> [String: Any]? { fields }
}
