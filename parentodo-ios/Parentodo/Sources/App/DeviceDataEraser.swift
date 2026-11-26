import Foundation
import Intents
import UserNotifications

/// Removes the signed-in user's data from this device. Every sign-out runs it, so a second device
/// that Firebase signs out after an account deletion keeps nothing either.
@MainActor
final class DeviceDataEraser {
    struct Step {
        let name: String
        /// A required step that fails stops the erase; the steps after it have not run.
        let isRequired: Bool
        let run: @MainActor (SignOutReason, FamilyDataStore) async throws -> Void
    }

    private let steps: [Step]
    private var isErasing = false

    init(steps: [Step]) {
        self.steps = steps
    }

    /// Signing out of Auth notifies the auth-state listener, which asks for an erase again; that
    /// second call returns at once.
    func erase(reason: SignOutReason, store: FamilyDataStore) async throws {
        guard !isErasing else { return }
        isErasing = true
        defer { isErasing = false }
        for step in steps {
            do {
                try await step.run(reason, store)
            } catch where !step.isRequired {
                CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "eraseDevice", "step": step.name]))
            }
        }
    }
}

extension DeviceDataEraser {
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
            Step(name: "listeners", isRequired: false) { _, store in
                store.resetSession()
                rescheduleCoordinator.resetSession()
            },
            Step(name: "firestore", isRequired: false) { _, _ in
                await FirestoreFactory.terminateAndClearAll()
            },
            Step(name: "badge", isRequired: false) { _, _ in
                try await UNUserNotificationCenter.current().setBadgeCount(0)
            },
            Step(name: "preferences", isRequired: false) { _, _ in
                PreferenceStore.eraseUserData()
                GuideEndedNoticeLog.shared.eraseAll()
                RescheduleCoordinator.eraseHabitStreaksFile()
            },
            Step(name: "analytics", isRequired: false) { _, _ in
                CrashLogger.setUserID(nil)
                analytics.eraseIdentity()
            },
            Step(name: "siri", isRequired: false) { _, _ in
                try await INInteraction.deleteAll()
            }
        ])
    }
}
