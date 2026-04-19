import Foundation

/// Firebase-free protocol for cancellable long-lived subscriptions
/// (Firestore snapshot listeners, Combine subscriptions, etc.).
///
/// Models/ may store and cancel listeners through this protocol without
/// importing the Firebase SDK (which would violate `MODEL_NO_FIREBASE`).
/// Concrete conformers live in the Repositories/ layer and wrap the
/// underlying SDK handle (e.g. `FirestoreListenerHandle` wraps
/// `ListenerRegistration`).
///
/// Contract: `cancel()` must be idempotent — calling it multiple times
/// (e.g. explicit cleanup plus `deinit` belt-and-suspenders) is harmless.
///
/// DETERMINISTIC REGRESSION PREVENTION:
///   - `MODEL_NO_UNTYPED_HANDLE` rule forbids `AnyObject?` / `Any?` stored
///     properties with listener-like names in Models/ — forces use of this
///     typed protocol instead.
///   - `HANDLE_REQUIRES_DEINIT_CLEANUP` rule forbids types that store a
///     `ListenerHandle?` without a `deinit` that calls `.cancel()`.
///   - `REPOSITORY_LISTEN_FUNC_RETURN_TYPE` rule forbids Repository
///     protocol `listen*` functions from returning anything other than
///     `ListenerHandle?`.
protocol ListenerHandle: AnyObject {
    /// Stop the underlying subscription and release all resources. Idempotent.
    func cancel()
}
