import Foundation
@preconcurrency import FirebaseFirestore

final class OperationListenerDelivery: @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false
    private var tail: Task<Void, Never>?

    func enqueue(
        _ operations: [TodoMutationOperation],
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) {
        lock.lock()
        let predecessor = tail
        tail = Task { @MainActor [weak self] in
            await predecessor?.value
            guard let self, !cancelled else { return }
            onChange(operations)
        }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        tail?.cancel()
        tail = nil
        lock.unlock()
    }

    private var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }
}

final class OperationListenerHandle: ListenerHandle {
    private var registration: ListenerRegistration?
    private let delivery: OperationListenerDelivery

    init(registration: ListenerRegistration, delivery: OperationListenerDelivery) {
        self.registration = registration
        self.delivery = delivery
    }

    func cancel() {
        delivery.cancel()
        registration?.remove()
        registration = nil
    }

    deinit {
        cancel()
    }
}
