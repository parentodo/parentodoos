import Foundation
import Testing
@testable import Parentodo

@Suite("Session")
@MainActor
struct SessionTests {
    private struct AuthFailure: Error {}

    @MainActor
    private final class Harness {
        let auth = MockAuthRepository()
        let appState = AppState()
        var erased: [SignOutReason] = []
        var authFails = false
        var duringErase: (@MainActor () async -> Void)?
        private(set) var session: Session?
        private let captureBefore = FuzzyTodoCaptureRuntime.capture

        /// Session points the process-wide Siri capture at its store; the next suite gets back what it had.
        func restoreCapture() {
            FuzzyTodoCaptureRuntime.capture = captureBefore
        }

        func make() -> Session {
            let auth = auth
            let eraser = DeviceDataEraser(steps: [
                DeviceDataEraser.Step(name: "auth", isRequired: true) { [self] reason, _ in
                    if authFails { throw AuthFailure() }
                    erased.append(reason)
                    await duringErase?()
                }
            ])
            let made = Session(appState: appState, authRepository: auth, eraser: eraser) { session in
                SessionGraph(
                    userRepository: MockUserRepository(),
                    familyRepository: MockFamilyRepository(),
                    todoRepository: MockTodoRepository(),
                    authRepository: auth,
                    geoRepository: MockGeoRepository(),
                    session: session
                )
            }
            session = made
            return made
        }
    }

    private static func captureTarget() -> ObjectIdentifier? {
        FuzzyTodoCaptureRuntime.capture.map { ObjectIdentifier($0) }
    }

    @Test("signing out replaces the repositories, the store, the login view model and the capture target", ProcessWideStateSerialized())
    func signOutRebuildsGraph() async throws {
        let harness = Harness()
        defer { harness.restoreCapture() }
        let session = harness.make()
        let before = session.graph

        try await session.signOut(reason: .userRequested)

        let after = session.graph
        #expect(harness.erased == [.userRequested])
        let sameStore = after.store === before.store
        let sameLoginViewModel = after.loginViewModel === before.loginViewModel
        let sameUserRepository = ObjectIdentifier(after.userRepository as AnyObject)
            == ObjectIdentifier(before.userRepository as AnyObject)
        #expect(!sameStore)
        #expect(!sameLoginViewModel)
        #expect(!sameUserRepository)
        #expect(Self.captureTarget() == ObjectIdentifier(after.store))
        #expect(!session.isSigningOut)
    }

    @Test("a new session points the capture at its store", ProcessWideStateSerialized())
    func launchPointsCaptureAtStore() {
        let harness = Harness()
        defer { harness.restoreCapture() }
        let session = harness.make()
        #expect(Self.captureTarget() == ObjectIdentifier(session.graph.store))
    }

    @Test("when the Auth sign-out fails the session keeps its graph and reports the failure", ProcessWideStateSerialized())
    func failedSignOutKeepsGraph() async {
        let harness = Harness()
        defer { harness.restoreCapture() }
        harness.authFails = true
        let session = harness.make()
        let before = session.graph

        await #expect(throws: AuthFailure.self) {
            try await session.signOut(reason: .userRequested)
        }

        let sameGraph = session.graph === before
        #expect(sameGraph)
        #expect(!session.isSigningOut)
    }

    @Test("a sign-out forced by the SDK erases the device and shows the login screen", ProcessWideStateSerialized())
    func sdkSignOutErasesAndShowsLogin() async throws {
        let harness = Harness()
        defer { harness.restoreCapture() }
        harness.appState.currentUserUID = "uid"
        harness.appState.currentFlow = .main
        _ = harness.make()
        let handler = try #require(harness.auth.signedOutHandler)

        await handler()

        #expect(harness.erased == [.signedOutBySDK])
        #expect(harness.appState.currentUserUID == nil)
        #expect(harness.appState.currentFlow == .login)
    }

    @Test("the Auth listener ignores the sign-out the session itself started", ProcessWideStateSerialized())
    func ownSignOutIsNotErasedTwice() async throws {
        let harness = Harness()
        defer { harness.restoreCapture() }
        harness.appState.currentUserUID = "uid"
        harness.appState.currentFlow = .main
        let session = harness.make()
        let handler = try #require(harness.auth.signedOutHandler)
        harness.duringErase = { await handler() }

        try await session.signOut(reason: .userRequested)

        #expect(harness.erased == [.userRequested])
        #expect(harness.appState.currentFlow == .main, "the caller, not the listener, owns the navigation")
    }

    @Test("a sign-out for a deleted account leaves its notice for the login screen", ProcessWideStateSerialized())
    func accountDeletedLeavesNotice() async throws {
        let harness = Harness()
        defer { harness.restoreCapture() }
        let session = harness.make()
        let notice = AccountDeletionNotice(state: .finishingSoon)

        try await session.signOut(reason: .accountDeleted(notice))

        #expect(harness.appState.accountDeletionNotice == notice)
    }

    @Test("an ordinary sign-out leaves no notice", ProcessWideStateSerialized())
    func ordinarySignOutLeavesNoNotice() async throws {
        let harness = Harness()
        defer { harness.restoreCapture() }
        let session = harness.make()

        try await session.signOut(reason: .userRequested)

        #expect(harness.appState.accountDeletionNotice == nil)
    }

    @Test("the Auth listener does nothing when nobody was signed in", ProcessWideStateSerialized())
    func sdkSignOutWithoutUserIsIgnored() async throws {
        let harness = Harness()
        defer { harness.restoreCapture() }
        harness.appState.currentFlow = .login
        _ = harness.make()
        let handler = try #require(harness.auth.signedOutHandler)

        await handler()

        #expect(harness.erased.isEmpty)
    }
}
