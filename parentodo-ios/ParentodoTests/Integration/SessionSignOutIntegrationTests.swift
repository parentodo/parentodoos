import Foundation
import FirebaseAuth
import FirebaseFirestore
import Testing
@testable import Parentodo

/// The sign-out terminates Firestore, so these run the real eraser and the real repositories in one
/// process: a fake Firestore cannot show that the next session gets a working, emulator-bound instance.
@Suite("Session sign-out Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct SessionSignOutIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorUnreachable()
        }
        await EmulatorSetup.configure()
    }

    private struct EmulatorUnreachable: Error {}

    @MainActor
    static func makeSession(appState: AppState = AppState()) -> Session {
        let auth = AuthRepository()
        let eraser = DeviceDataEraser.live(
            authRepository: auth,
            analytics: FirebaseAnalyticsRepository(),
            rescheduleCoordinator: RescheduleCoordinator(notificationCenter: MockNotificationCenter())
        )
        return Session(appState: appState, authRepository: auth, eraser: eraser) { session in
            SessionGraph.live(authRepository: auth, geoRepository: MockGeoRepository(), session: session)
        }
    }

    @Test("after a sign-out the next user loads only their own family, from the emulator", ProcessWideStateSerialized())
    @MainActor func signOutThenSignInAsAnotherUser() async throws {
        let captureBefore = FuzzyTodoCaptureRuntime.capture
        defer { FuzzyTodoCaptureRuntime.capture = captureBefore }
        let session = Self.makeSession()
        let first = try await AuthenticatedFamilyFixture.make(prefix: "integ-session-a", includeChild: true)
        let firstStore = session.graph.store
        await firstStore.loadIfNeeded(uid: first.uid)
        #expect(firstStore.familyId == first.familyId)
        let firstDatabase = UserRepository.firestoreDB

        try await session.signOut(reason: .userRequested)

        #expect(Auth.auth().currentUser == nil)
        #expect(firstStore.familyId == nil)
        let second = try await AuthenticatedFamilyFixture.make(prefix: "integ-session-b", includeChild: true)
        defer { second.signOut() }
        let secondStore = session.graph.store
        await secondStore.loadIfNeeded(uid: second.uid)

        let database = UserRepository.firestoreDB
        let reusedTerminatedInstance = database === firstDatabase
        #expect(!reusedTerminatedInstance)
        #expect(database.settings.host == EmulatorEndpoints.firestoreHost)
        #expect(secondStore.isLoaded)
        #expect(secondStore.familyId == second.familyId)
        #expect(Set(secondStore.members.map(\.id)) == Set([second.parentMemberId] + second.childMemberIds))
    }

    @Test(
        "a fenced sign-in erases while the login screen stays; the next sign-in and a Siri capture then work",
        ProcessWideStateSerialized()
    )
    @MainActor func fencedSignInThenNormalSignInThenCapture() async throws {
        let captureBefore = FuzzyTodoCaptureRuntime.capture
        defer { FuzzyTodoCaptureRuntime.capture = captureBefore }
        let appState = AppState()
        appState.currentFlow = .login
        let session = Self.makeSession(appState: appState)
        let fenced = try await AuthenticatedFamilyFixture.make(prefix: "integ-fenced")
        try await Self.writeFence(uid: fenced.uid)
        let staleLogin = session.graph.loginViewModel

        await #expect(throws: AccountDeletionRequested.self) {
            try await staleLogin.finalizeUser(fenced.auth)
        }

        #expect(Auth.auth().currentUser == nil)
        #expect(appState.accountDeletionNotice == AccountDeletionNotice(state: .alreadyRequested))
        #expect(appState.currentFlow == .login)
        let keptStaleLogin = session.graph.loginViewModel === staleLogin
        #expect(!keptStaleLogin)

        let next = try await AuthenticatedFamilyFixture.make(prefix: "integ-after-fence")
        defer { next.signOut() }
        try await session.graph.loginViewModel.finalizeUser(next.auth)
        #expect(session.graph.loginViewModel.isAuthenticated)

        let title = "After the fence \(UUID().uuidString.prefix(8))"
        let plan = FuzzyTodoCapturePlan(title: title, scope: .month(year: 2099, month: 6, portion: .mid))
        let outcome = await FuzzyTodoCaptureFlow.run(
            title, year: nil, isSupported: true,
            resolve: { _, _ in .success(plan) }
        )
        switch outcome {
        case .queued, .saved: break
        default: Issue.record("the capture did not reach the new session: \(outcome)")
        }

        #expect(session.graph.store.familyId == next.familyId)
        let operations = try await UserRepository.firestoreDB
            .collection("family").document(next.familyId).collection("operations")
            .getDocuments(source: .server)
        #expect(!operations.isEmpty, "the capture's operation did not reach the emulator")
    }

    /// The server writes the fence with the Admin SDK; the emulator's owner token stands in for it.
    private static func writeFence(uid: String) async throws {
        let url = try #require(URL(string: EmulatorEndpoints.firestoreBaseURL
            + "/v1/projects/\(EmulatorEndpoints.projectID)/databases/(default)/documents/accountDeletions/\(uid)"))
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": [
            "created_at": ["timestampValue": "2026-11-26T00:00:00Z"],
            "families": ["mapValue": ["fields": [String: Any]()]],
            "database_done": ["booleanValue": false]
        ]])
        let (_, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
    }
}
