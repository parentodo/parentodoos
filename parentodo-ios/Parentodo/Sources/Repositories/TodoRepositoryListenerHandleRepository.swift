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
