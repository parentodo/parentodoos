import Foundation
import Intents
import UserNotifications

/// Ends the signed-in session on this device. Every sign-out runs it; the user-data steps run only for a
/// reason that erases device data (SignOutReason.erasesDeviceData), so a live account's unsynced writes
/// survive a sign-out the user did not choose.
@MainActor
final class DeviceDataEraser {
    struct Step {
        let name: String
        /// A required step that fails stops the erase; the steps after it have not run.
        let isRequired: Bool
        /// The step deletes the user's data (Firestore cache, preferences, Siri). It runs only for a reason
        /// that erases device data, and again when a different uid signs in after a sign-out that kept it.
        let erasesUserData: Bool
        let run: @MainActor (SignOutReason, FamilyDataStore) async throws -> Void

        init(
            name: String,
            isRequired: Bool,
            erasesUserData: Bool = false,
            run: @escaping @MainActor (SignOutReason, FamilyDataStore) async throws -> Void
        ) {
            self.name = name
            self.isRequired = isRequired
            self.erasesUserData = erasesUserData
            self.run = run
        }
    }

    private let steps: [Step]
    private var isErasing = false

    init(steps: [Step]) {
        self.steps = steps
    }

    /// Signing out of Auth notifies the auth-state listener, which asks for an erase again; that
    /// second call returns at once.
    /// Returns false when a user-data step failed, so the data may still be on the device.
    @discardableResult
    func erase(reason: SignOutReason, store: FamilyDataStore) async throws -> Bool {
        guard !isErasing else { return true }
        isErasing = true
        defer { isErasing = false }
        var erased = true
        for step in steps where reason.erasesDeviceData || !step.erasesUserData {
            do {
                try await step.run(reason, store)
            } catch where !step.isRequired {
                if step.erasesUserData { erased = false }
                CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "eraseDevice", "step": step.name]))
            }
        }
        return erased
    }

    /// The user-data steps alone, for data a previous sign-out kept when a different uid signs in.
    /// Returns false when any of them failed (r4 N7): then the old data may still be on the device.
    func eraseRetainedData(store: FamilyDataStore) async -> Bool {
        guard !isErasing else { return false }
        isErasing = true
        defer { isErasing = false }
        var erased = true
        for step in steps where step.erasesUserData {
            do {
                try await step.run(.userRequested, store)
            } catch {
                erased = false
                CrashLogger.record(DiagnosticEvent(
                    error: error, context: ["action": "eraseRetainedData", "step": step.name]
                ))
            }
        }
        return erased
    }
}

/// r5 F1: a Firestore cache could not be cleared; FirestoreFactory keeps it for the next clear.
struct FirestoreCacheNotCleared: Error {}

extension DeviceDataEraser {
    /// The Firestore cache step. A cache the factory could not clear is a failed step (r5 F1, fu A1), so the
    /// erase reports it and the data's owner is kept.
    static func firestoreStep(
        clearAll: @escaping @MainActor () async -> Bool = { await FirestoreFactory.terminateAndClearAll() }
    ) -> Step {
        Step(name: "firestore", isRequired: false, erasesUserData: true) { _, _ in
            guard await clearAll() else { throw FirestoreCacheNotCleared() }
        }
    }

    /// Runs after the Auth sign-out for every reason, so the reset is a sign-out: it clears the pending and the
    /// delivered notifications even before this process had a session. Owner 2026-11-27: a launch whose stored
    /// session is refused (accountGone, sessionInvalid) clears both, as a sign-out does (Q9).
    static func listenersStep(rescheduleCoordinator: RescheduleCoordinator) -> Step {
        Step(name: "listeners", isRequired: false) { _, store in
            store.resetSession()
            rescheduleCoordinator.resetSession(signedOut: true)
        }
    }

    /// Auth goes first because it is the only step that can refuse: a failed sign-out then leaves
    /// the session as it was instead of a signed-in user with an erased device.
    static func live(
        authRepository: AuthRepositoryProtocol,
        analytics: FirebaseAnalyticsRepository,
        rescheduleCoordinator: RescheduleCoordinator
    ) -> DeviceDataEraser {
        DeviceDataEraser(steps: [
            Step(name: "auth", isRequired: true) { reason, _ in
                if case .accountDeleted = reason { await authRepository.disconnectProvider() }
                try authRepository.signOut()
            },
            listenersStep(rescheduleCoordinator: rescheduleCoordinator),
            firestoreStep(),
            Step(name: "badge", isRequired: false) { _, _ in
                try await UNUserNotificationCenter.current().setBadgeCount(0)
            },
            Step(name: "preferences", isRequired: false, erasesUserData: true) { _, _ in
                PreferenceStore.eraseUserData()
                GuideEndedNoticeLog.shared.eraseAll()
                RescheduleCoordinator.eraseHabitStreaksFile()
            },
            Step(name: "analytics", isRequired: false) { _, _ in
                CrashLogger.setUserID(nil)
                analytics.eraseIdentity()
            },
            Step(name: "siri", isRequired: false, erasesUserData: true) { _, _ in
                try await INInteraction.deleteAll()
            }
        ])
    }
}
