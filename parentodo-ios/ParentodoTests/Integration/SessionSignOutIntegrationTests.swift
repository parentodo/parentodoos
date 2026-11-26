import Foundation
import FirebaseAuth
import FirebaseFirestore
import Testing
@testable import Parentodo

/// The sign-out terminates Firestore, so these run the real eraser and the real repositories in one
/// process: a fake Firestore cannot show that the next session gets a working, emulator-bound instance.
@Suite("Session sign-out Integration", .serialized, .tags(.integration))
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
            SessionGraph.live(authRepository: auth, geoRepository: GeoRepository(), session: session)
        }
    }

    @Test("after a sign-out the next user loads only their own family, from the emulator", ProcessWideStateSerialized())
    @MainActor func signOutThenSignInAsAnotherUser() async throws {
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
}
