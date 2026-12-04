import Foundation
import FirebaseFirestore

// MARK: - ListenerHandle Wrapper

/// Firebase-free conformer to `ListenerHandle` that wraps a Firestore
/// `ListenerRegistration`. Lives in the Repositories/ layer (which is allowed
/// to import FirebaseFirestore) so Models/ can hold the listener via the
/// pure-Foundation `ListenerHandle` protocol.
///
/// `cancel()` is idempotent — subsequent calls are no-ops after the first.
/// `deinit` acts as a belt-and-suspenders safety net: if the holder forgets
/// to call `cancel()` before being deallocated, the listener is still torn
/// down before the Firestore gRPC channel holds the process alive.
final class FirestoreListenerHandle: ListenerHandle {
    private var registration: ListenerRegistration?

    init(_ registration: ListenerRegistration) {
        self.registration = registration
    }

    func cancel() {
        registration?.remove()
        registration = nil
    }

    deinit {
        registration?.remove()
    }
}
final class CompositeFirestoreListenerHandle: ListenerHandle {
    private var handles: [ListenerHandle]
    private var onCancel: (() -> Void)?

    init(_ handles: [ListenerHandle], onCancel: (() -> Void)? = nil) {
        var seen = Set<ObjectIdentifier>()
        self.handles = handles.filter { seen.insert(ObjectIdentifier($0)).inserted }
        self.onCancel = onCancel
    }

    func cancel() {
        let current = handles
        let cancellation = onCancel
        handles.removeAll()
        onCancel = nil
        cancellation?()
        current.forEach { $0.cancel() }
    }

    deinit {
        cancel()
    }
}

@MainActor
final class TodoGenerationListenerState {
    private weak var repository: TodoRepository?
    private let onChange: @MainActor ([Todo]) -> Void
    private let onListenerEvent: @MainActor (TodoListenerEvent) -> Void
    private var rows: [(id: String, data: [String: Any])] = []
    private var generations: [String: ActiveGuideGeneration] = [:]
    private var inactiveSubscriptionIds: Set<String> = []
    private var todosInitialized = false
    private var subscriptionsInitialized = false
    private var todosFailed = false
    private var subscriptionsFailed = false
    private var valid = true

    init(
        repository: TodoRepository,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void = { _ in }
    ) {
        self.repository = repository
        self.onChange = onChange
        self.onListenerEvent = onListenerEvent
    }
    func invalidate() {
        valid = false
    }

    func updateTodos(_ rows: [(id: String, data: [String: Any])]) {
        guard valid else { return }
        if todosFailed {
            todosFailed = false
            onListenerEvent(.recovered(projection: .todos))
        }
        self.rows = rows
        todosInitialized = true
        emit()
    }

    func updateTodosFailure(_ message: String) {
        guard valid else { return }
        todosFailed = true
        onListenerEvent(.failed(projection: .todos, message: message))
    }

    func updateSubscriptions(
        _ generations: [String: ActiveGuideGeneration],
        inactiveSubscriptionIds: Set<String>
    ) {
        guard valid else { return }
        self.generations = generations
        self.inactiveSubscriptionIds = inactiveSubscriptionIds
        subscriptionsInitialized = true
        if subscriptionsFailed {
            subscriptionsFailed = false
            onListenerEvent(.recovered(projection: .guideSubscriptions))
        }
        emit()
    }

    func updateSubscriptionsFailure(_ message: String) {
        guard valid else { return }
        subscriptionsFailed = true
        onListenerEvent(.failed(projection: .guideSubscriptions, message: message))
    }

    private func emit() {
        guard todosInitialized, subscriptionsInitialized, let repository else { return }
        onChange(repository.projectedTodos(
            documents: rows,
            activeGenerationBySubscription: generations,
            inactiveSubscriptionIds: inactiveSubscriptionIds
        ))
    }
}
