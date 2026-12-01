import Foundation
import Testing
@testable import Parentodo

/// Pins what a session change does to the pending notification queue: S8b (the launch keeps the last process's queue
/// until this process had a session) and owner Q2/Q10 (a launch with no valid session clears it). Split from
/// ReconcilerDefectPinTests to keep both files within the test-file budget.
@Suite("Reconciler session pins", .serialized)
@MainActor
struct ReconcilerSessionPinTests {

    private func resetProcessWideState() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
    }

    // MARK: - S8b: the launch keeps the last process's queue until this process had a session

    @Test("S8b: the first activation of a process keeps the pending queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func firstActivationKeepsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.activateSession(NotificationSession(userId: "u", familyId: "f", generation: 1))

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
        #expect(center.removedIdentifiers.isEmpty)
    }

    @Test("S8b: a nil-session reset before any session keeps the pending queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func nilResetBeforeSessionKeepsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.resetSession(signedOut: false)

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
    }

    @Test("S8b: a reset after a session existed in this process clears the pending queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func resetAfterSessionClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        coordinator.activateSession(NotificationSession(userId: "u", familyId: "f", generation: 1))
        center.addedIdentifiers = ["scheduled-for-this-session"]

        coordinator.resetSession(signedOut: false)

        #expect(center.addedIdentifiers.isEmpty)
    }

    @Test("S8b: a sign-out reset clears the pending queue even before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func signedOutResetClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.resetSession(signedOut: true)

        #expect(center.addedIdentifiers.isEmpty)
    }

    // The app's two sign-out events (ParentodoApp's user and flow changes) call these, so a sign-out that keeps the
    // last user's queue fails here, not only in a direct resetSession call (review fsched-pins finding 1).
    @Test("S8b: a user change away from a signed-in user clears the queue even before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func userChangeFromUserClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-user"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.userChanged(from: "previous-user")

        #expect(center.addedIdentifiers.isEmpty)
    }

    @Test("S8b: a user change from no user (launch or sign-in) keeps the queue before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func userChangeFromNoUserKeepsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.userChanged(from: nil)

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
    }

    @Test("S8b: leaving the main flow for login or onboarding clears the queue even before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)), arguments: [AppState.AppFlow.login, .onboarding])
    func leavingMainFlowClearsQueue(to flow: AppState.AppFlow) {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-user"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.flowChanged(from: .main, to: flow)

        #expect(center.addedIdentifiers.isEmpty)
    }

    // Owner Q2/Q10 (2026-11-25), review fsched-pins r3: only the launch's explicit "no valid session" result clears the
    // pending queue. The screen decides nothing: a valid-session launch can show start first, because SplashView's 2 s
    // timer can fire before RootView's session check returns. The tray stays at first activation (Q9).
    @Test("Q2/Q10: a valid-session launch that shows start before its session check returns keeps the queue and tray",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func validSessionLaunchThroughStartKeepsQueueAndTray() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.flowChanged(from: .splash, to: .start)
        coordinator.launchSessionChecked(.validSession)
        coordinator.flowChanged(from: .start, to: .main)
        coordinator.userChanged(from: nil)
        coordinator.activateSession(NotificationSession(userId: "u", familyId: "f", generation: 1))

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
        #expect(center.deliveredClears == 0)
    }

    @Test("Q2/Q10: a launch whose session check finds no valid session clears the queue and keeps the tray",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func noValidSessionLaunchClearsQueueKeepsTray() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-user"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.flowChanged(from: .splash, to: .start)
        coordinator.launchSessionChecked(.noValidSession)

        #expect(center.addedIdentifiers.isEmpty)
        #expect(center.deliveredClears == 0)
    }

    @Test("Q2/Q10: a launch that lands on main or tutorial keeps the queue until its session is ready",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)), arguments: [AppState.AppFlow.main, .tutorial])
    func launchWithSessionKeepsQueue(landingOn flow: AppState.AppFlow) {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.flowChanged(from: .splash, to: flow)

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
    }

}
