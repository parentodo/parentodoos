import Foundation
import FirebaseFirestore
@testable import Parentodo

/// The server half of the sync storage fake: the documents every device commits to, and the server clock that
/// replaces `FieldValue.serverTimestamp()` when a write reaches the server.
@MainActor
final class FakeSyncServer {
    var documents: [String: [String: Any]] = [:]
    var clock: Date

    init(clock: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.clock = clock
    }
}

/// One device's `TodoSyncStorage` over a shared `FakeSyncServer`. It keeps a device cache, a FIFO of op doc
/// writes that have not reached the server, and runs each transaction on the server documents: all reads first,
/// writes applied together at the end. Offline, a transaction fails with Firestore code 14 (unavailable), as the
/// SDK's transactions do. `transactionHook` runs before each transaction, so a test can hold or fail one step.
@MainActor
final class FakeTodoSyncStorage: TodoSyncStorage {
    let server: FakeSyncServer
    var isOnline = true
    var transactionHook: ((TodoSyncTransactionKind) async throws -> Void)?
    /// When false, a committed transaction changes only the server; the device cache follows at the next
    /// `refreshCacheFromServer`, as a listener snapshot brings it.
    var commitsReachCache = true
    /// The Rules, for a test that needs them: a transaction that would write a path this returns true for commits
    /// nothing and fails with Firestore permission-denied, as the SDK reports a denied commit.
    var deniesWrite: ((TodoSyncTransactionKind, String) -> Bool)?
    /// The Rules for a transaction read: a get of a path this returns true for (given the server document, nil when
    /// there is none) fails with permission-denied.
    var deniesRead: ((String, [String: Any]?) -> Bool)?
    /// The Rules for a create: a flushed op doc write this returns true for is refused, so it reaches no server and
    /// leaves the device cache, as the SDK drops a rejected pending write.
    var deniesCreate: ((String) -> Bool)?
    private(set) var cache: [String: [String: Any]] = [:]
    private(set) var transactions: [TodoSyncTransactionKind] = []
    private var pendingWrites: [(path: TodoSyncDocumentPath, data: [String: Any])] = []
    private var todoListeners: [(familyId: String, onChange: ([(id: String, data: [String: Any])]) -> Void)] = []
    private var operationListeners: [(familyId: String, onChange: ([TodoMutationOperation]) -> Void)] = []

    init(server: FakeSyncServer = FakeSyncServer()) {
        self.server = server
    }

    /// Op doc writes still in the device's FIFO, oldest first.
    var pendingWritePaths: [TodoSyncDocumentPath] { pendingWrites.map(\.path) }

    func writeOperation(_ operation: TodoMutationOperation) {
        let path = TodoSyncDocumentPath.family(operation.familyId)
            .collection("operations").document(operation.id)
        let data = TodoRepository.operationDocumentData(operation)
        // The SDK reads a server timestamp that is still pending as null.
        cache[path.path] = Self.resolvingServerTimestamps(data, with: NSNull())
        pendingWrites.append((path, data))
    }

    /// Sends up to `count` of the oldest pending writes to the server, in order. Does nothing offline.
    func flushPendingWrites(count: Int = .max) {
        guard isOnline else { return }
        let sent = pendingWrites.prefix(count)
        pendingWrites.removeFirst(sent.count)
        for write in sent {
            if deniesCreate?(write.path.path) == true {
                cache.removeValue(forKey: write.path.path)
                continue
            }
            let data = Self.resolvingServerTimestamps(write.data, with: Timestamp(date: server.clock))
            server.documents[write.path.path] = data
            cache[write.path.path] = data
        }
    }

    /// Puts a server document in the device cache, as a listener snapshot would.
    func cacheServerDocument(_ path: TodoSyncDocumentPath) {
        cache[path.path] = server.documents[path.path]
    }

    func cachedOperations(familyId: String) async -> [TodoMutationOperation] {
        let prefix = TodoSyncDocumentPath.family(familyId).collection("operations").path + "/"
        return documents(in: cache, under: prefix)
            .compactMap { TodoRepository.operationFromDocument(id: $0.id, familyId: familyId, data: $0.data) }
            // The order of TodoRepository.operations(from:familyId:).
            .sorted { $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt }
    }

    func cachedTodoUpdatedAt(familyId: String, todoId: String) async throws -> Date {
        let path = TodoSyncDocumentPath.family(familyId).collection("todos").document(todoId)
        if cache[path.path] == nil {
            guard isOnline else { throw Self.unavailable }
            cacheServerDocument(path)
        }
        guard let timestamp = cache[path.path]?["updated_at"] as? Timestamp else {
            throw TodoLifecycleAPIError.schema("Todo updated_at is unavailable in the local revision cache")
        }
        return TodoMutationTimestampRepository.revisionDate(timestamp)
    }

    func runTransaction(_ body: @escaping TodoSyncTransactionBody, kind: TodoSyncTransactionKind) async throws {
        transactions.append(kind)
        if let transactionHook { try await transactionHook(kind) }
        guard isOnline else { throw Self.unavailable }
        let transaction = FakeSyncTransaction(documents: server.documents)
        transaction.deniesRead = deniesRead
        try body(transaction)
        let committed = try transaction.committed(serverTime: Timestamp(date: server.clock))
        if let deniesWrite, committed.keys.contains(where: { deniesWrite(kind, $0) }) {
            throw NSError(
                domain: FirestoreErrorDomain,
                code: FirestoreErrorCode.permissionDenied.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "Missing or insufficient permissions."]
            )
        }
        for (path, data) in committed {
            server.documents[path] = data
            if commitsReachCache { cache[path] = data }
        }
    }

    func listenTodos(
        familyId: String,
        onChange: @MainActor @escaping ([(id: String, data: [String: Any])]) -> Void,
        onError: @MainActor @escaping (String) -> Void
    ) -> ListenerHandle {
        todoListeners.append((familyId, onChange))
        return FakeSyncListenerHandle()
    }

    func listenOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        operationListeners.append((familyId, onChange))
        return FakeSyncListenerHandle()
    }

    /// Delivers the device cache to every listener, as one snapshot each.
    func deliverSnapshots() async {
        deliverTodoSnapshot()
        await deliverOperationSnapshot()
    }

    func deliverTodoSnapshot() {
        for listener in todoListeners {
            let prefix = TodoSyncDocumentPath.family(listener.familyId).collection("todos").path + "/"
            listener.onChange(documents(in: cache, under: prefix))
        }
    }

    func deliverOperationSnapshot() async {
        for listener in operationListeners {
            listener.onChange(await cachedOperations(familyId: listener.familyId))
        }
    }

    /// Copies one collection's server documents into the device cache, as a listener snapshot does. An op doc
    /// write still in the FIFO keeps its cached copy (latency compensation).
    func refreshCacheFromServer(collection: String, familyId: String) {
        let prefix = TodoSyncDocumentPath.family(familyId).collection(collection).path + "/"
        let pending = Set(pendingWrites.map(\.path.path))
        for (path, data) in server.documents
        where path.hasPrefix(prefix) && !path.dropFirst(prefix.count).contains("/") && !pending.contains(path) {
            cache[path] = data
        }
    }

    private func documents(
        in store: [String: [String: Any]],
        under prefix: String
    ) -> [(id: String, data: [String: Any])] {
        store.keys.sorted()
            .filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") }
            .compactMap { key in store[key].map { (String(key.dropFirst(prefix.count)), $0) } }
    }

    static let unavailable = NSError(
        domain: FirestoreErrorDomain,
        code: FirestoreErrorCode.unavailable.rawValue,
        userInfo: [NSLocalizedDescriptionKey: "Fake sync storage is offline."]
    )

    nonisolated static func resolvingServerTimestamps(_ data: [String: Any], with value: Any) -> [String: Any] {
        let sentinel = FieldValue.serverTimestamp()
        return data.mapValues { field in
            if let fieldValue = field as? FieldValue, fieldValue.isEqual(sentinel) { return value }
            return field
        }
    }
}

/// Reads see the server documents as they were when the transaction began; writes are kept and applied together.
private final class FakeSyncTransaction: TodoSyncTransaction {
    private let documents: [String: [String: Any]]
    private var writes: [(path: String, data: [String: Any], merge: Bool)] = []
    var deniesRead: ((String, [String: Any]?) -> Bool)?

    init(documents: [String: [String: Any]]) {
        self.documents = documents
    }

    func getDocument(_ path: TodoSyncDocumentPath) throws -> TodoSyncDocumentSnapshot {
        guard writes.isEmpty else {
            throw NSError(
                domain: FirestoreErrorDomain,
                code: FirestoreErrorCode.invalidArgument.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "A transaction read must come before every write."]
            )
        }
        if deniesRead?(path.path, documents[path.path]) == true {
            throw NSError(
                domain: FirestoreErrorDomain,
                code: FirestoreErrorCode.permissionDenied.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "Missing or insufficient permissions."]
            )
        }
        return TodoSyncDocumentSnapshot(documentID: path.documentID, data: documents[path.path])
    }

    func setData(_ data: [String: Any], forDocument path: TodoSyncDocumentPath) {
        writes.append((path.path, data, false))
    }

    func updateData(_ fields: [String: Any], forDocument path: TodoSyncDocumentPath) {
        writes.append((path.path, fields, true))
    }

    /// The documents this transaction writes. An update of a missing document fails the whole transaction.
    func committed(serverTime: Timestamp) throws -> [String: [String: Any]] {
        var result: [String: [String: Any]] = [:]
        for write in writes {
            let fields = FakeTodoSyncStorage.resolvingServerTimestamps(write.data, with: serverTime)
            guard write.merge else {
                result[write.path] = fields
                continue
            }
            guard let current = result[write.path] ?? documents[write.path] else {
                throw NSError(
                    domain: FirestoreErrorDomain,
                    code: FirestoreErrorCode.notFound.rawValue,
                    userInfo: [NSLocalizedDescriptionKey: "No document to update: \(write.path)"]
                )
            }
            result[write.path] = current.merging(fields) { _, new in new }
        }
        return result
    }
}

private final class FakeSyncListenerHandle: ListenerHandle {
    func cancel() {}
}
