import Foundation
import Testing
@testable import Parentodo

/// Review r2 B3: a sign-out the user did not choose, on an account that may be live (a password reset on
/// another device, a disabled account, the SDK dropping the user), keeps the Firestore cache with its
/// unsynced writes, the preferences and Siri. The same uid signing in again gets them back; a different uid
/// erases them first. Only Sign Out, Delete Account and the server's "account gone" erase at once.
@Suite("Session keeps a live account's data", .serialized)
@MainActor
struct SessionRetainedDataTests {
    private static let uid = "live-uid"

    @MainActor
    private final class Harness {
        let auth = MockAuthRepository()
        let appState = AppState()
        var steps: [String] = []
        private let captureBefore = FuzzyTodoCaptureRuntime.capture

        init() {
            PreferenceStore.clearRetainedDataUID()
            auth.stubbedCurrentAuthResult = AuthResult(
                uid: SessionRetainedDataTests.uid, email: nil, displayName: nil, photoURL: nil, providerID: "password"
            )
        }

        func tearDown() {
            FuzzyTodoCaptureRuntime.capture = captureBefore
            PreferenceStore.clearRetainedDataUID()
        }

        func make() -> Session {
            let auth = auth
            let eraser = DeviceDataEraser(steps: [
                DeviceDataEraser.Step(name: "auth", isRequired: true) { [self] _, _ in steps.append("auth") },
                DeviceDataEraser.Step(name: "listeners", isRequired: false) { [self] _, _ in steps.append("listeners") },
                DeviceDataEraser.Step(name: "firestore", isRequired: false, erasesUserData: true) { [self] _, _ in
                    steps.append("firestore")
                },
                DeviceDataEraser.Step(name: "preferences", isRequired: false, erasesUserData: true) { [self] _, _ in
                    steps.append("preferences")
                }
            ])
            return Session(appState: appState, authRepository: auth, eraser: eraser) { session in
                SessionGraph(
                    userRepository: MockUserRepository(),
                    familyRepository: MockFamilyRepository(),
                    todoRepository: MockTodoRepository(),
                    authRepository: auth,
                    geoRepository: MockGeoRepository(),
                    session: session
                )
            }
        }
    }

    @Test("a launch sign-out of a live account keeps its data and records whose it is", ProcessWideStateSerialized())
    func sessionInvalidKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()

        try await session.signOut(reason: .sessionInvalid)

        #expect(harness.steps == ["auth", "listeners"])
        #expect(PreferenceStore.retainedDataUID() == Self.uid)
    }

    @Test("an SDK sign-out keeps the data of the uid that was signed in", ProcessWideStateSerialized())
    func signedOutBySDKKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.auth.stubbedCurrentAuthResult = nil
        harness.appState.currentUserUID = Self.uid
        let session = harness.make()

        try await session.signOut(reason: .signedOutBySDK)

        #expect(harness.steps == ["auth", "listeners"])
        #expect(PreferenceStore.retainedDataUID() == Self.uid)
    }

    @Test("the same uid signing in again keeps the data it left", ProcessWideStateSerialized())
    func sameUIDKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.signOut(reason: .sessionInvalid)
        harness.steps = []

        await session.prepareForSignIn(uid: Self.uid)

        #expect(harness.steps.isEmpty)
        #expect(PreferenceStore.retainedDataUID() == nil)
    }

    @Test("a different uid signing in erases the kept data first", ProcessWideStateSerialized())
    func differentUIDErasesFirst() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.signOut(reason: .sessionInvalid)
        harness.steps = []

        await session.prepareForSignIn(uid: "another-uid")

        #expect(harness.steps == ["firestore", "preferences"])
        #expect(PreferenceStore.retainedDataUID() == nil)
    }

    @Test("Sign Out, Delete Account and a gone account erase at once and keep no record", ProcessWideStateSerialized(), arguments: [
        SignOutReason.userRequested, .accountGone, .accountDeleted(AccountDeletionNotice(state: .alreadyRequested))
    ])
    func erasingReasons(reason: SignOutReason) async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        PreferenceStore.saveRetainedDataUID("earlier-uid")
        let session = harness.make()

        try await session.signOut(reason: reason)

        #expect(harness.steps == ["auth", "listeners", "firestore", "preferences"])
        #expect(PreferenceStore.retainedDataUID() == nil)
    }
}
