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
        var firestoreFails = false
        private let captureBefore = FuzzyTodoCaptureRuntime.capture

        init() {
            PreferenceStore.clearDataOwnerUID()
            auth.stubbedCurrentAuthResult = AuthResult(
                uid: SessionRetainedDataTests.uid, email: nil, displayName: nil, photoURL: nil, providerID: "password"
            )
        }

        func tearDown() {
            FuzzyTodoCaptureRuntime.capture = captureBefore
            PreferenceStore.clearDataOwnerUID()
        }

        func make() -> Session {
            let auth = auth
            let eraser = DeviceDataEraser(steps: [
                DeviceDataEraser.Step(name: "auth", isRequired: true) { [self] _, _ in steps.append("auth") },
                DeviceDataEraser.Step(name: "listeners", isRequired: false) { [self] _, _ in steps.append("listeners") },
                DeviceDataEraser.Step(name: "firestore", isRequired: false, erasesUserData: true) { [self] _, _ in
                    steps.append("firestore")
                    if firestoreFails { throw RetainedDataEraseFailed() }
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

    @Test("r3 B4: a launch with an expired token, then the same user signing in again, keeps the data", ProcessWideStateSerialized())
    func expiredTokenAtLaunchThenSameUserKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.auth.stubbedSessionValidationError = SessionEnded(accountGone: false)
        let session = harness.make()
        let viewModel = LoginViewModel(signIn: SignInService(
            authRepository: harness.auth, userRepository: MockUserRepository(), geoRepository: MockGeoRepository(),
            session: session
        ))

        let resumed = await viewModel.checkExistingSession()
        #expect(resumed == nil)
        #expect(harness.auth.currentAuthResult() == nil, "the mock, like the SDK, has no current user after SessionEnded")
        harness.auth.stubbedSessionValidationError = nil
        try await viewModel.signIn.finalize(AuthResult(
            uid: Self.uid, email: nil, displayName: nil, photoURL: nil, providerID: "password"
        ))

        #expect(!harness.steps.contains("firestore"), "the same user's unsynced writes survive")
    }

    @Test("a launch sign-out of a live account keeps its data and records whose it is", ProcessWideStateSerialized())
    func sessionInvalidKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)

        try await session.signOut(reason: .sessionInvalid)

        #expect(harness.steps == ["auth", "listeners"])
        #expect(PreferenceStore.dataOwnerUID() == Self.uid)
    }

    @Test("an SDK sign-out keeps the data of the uid that was signed in", ProcessWideStateSerialized())
    func signedOutBySDKKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.auth.stubbedCurrentAuthResult = nil
        harness.appState.currentUserUID = Self.uid
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)

        try await session.signOut(reason: .signedOutBySDK)

        #expect(harness.steps == ["auth", "listeners"])
        #expect(PreferenceStore.dataOwnerUID() == Self.uid)
    }

    @Test("the same uid signing in again keeps the data it left", ProcessWideStateSerialized())
    func sameUIDKeepsData() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)
        try await session.signOut(reason: .sessionInvalid)
        harness.steps = []

        try await session.prepareForSignIn(uid: Self.uid)

        #expect(harness.steps.isEmpty)
        #expect(PreferenceStore.dataOwnerUID() == Self.uid)
    }

    @Test("a different uid signing in erases the kept data first", ProcessWideStateSerialized())
    func differentUIDErasesFirst() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)
        try await session.signOut(reason: .sessionInvalid)
        harness.steps = []

        try await session.prepareForSignIn(uid: "another-uid")

        #expect(harness.steps == ["firestore", "preferences"])
        #expect(PreferenceStore.dataOwnerUID() == "another-uid")
    }

    @Test("r4 N7: a failed erase keeps the old owner, refuses the new uid, and is retried at the next sign-in", ProcessWideStateSerialized())
    func failedEraseKeepsOldOwnerAndRetries() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)
        harness.firestoreFails = true

        await #expect(throws: RetainedDataEraseFailed.self) {
            try await session.prepareForSignIn(uid: "another-uid")
        }
        #expect(PreferenceStore.dataOwnerUID() == Self.uid, "the old data is still the old owner's")

        harness.firestoreFails = false
        harness.steps = []
        try await session.prepareForSignIn(uid: "another-uid")
        #expect(harness.steps == ["firestore", "preferences"])
        #expect(PreferenceStore.dataOwnerUID() == "another-uid")
    }

    @Test("r5 F1: an erasing sign-out whose user-data erase fails keeps the owner, so a different uid still erases first", ProcessWideStateSerialized())
    func failedEraseOnSignOutKeepsOwner() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)
        harness.firestoreFails = true

        try await session.signOut(reason: .userRequested)

        #expect(PreferenceStore.dataOwnerUID() == Self.uid)
    }

    @Test("r5 F2: a sign-in refused because the old data could not be erased tells the person why", ProcessWideStateSerialized())
    func refusedSignInLeavesANotice() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()
        try await session.prepareForSignIn(uid: Self.uid)
        harness.firestoreFails = true

        await #expect(throws: RetainedDataEraseFailed.self) {
            try await session.prepareForSignIn(uid: "another-uid")
        }

        #expect(harness.appState.signInNotice == RetainedDataEraseFailed.message)
        #expect(RetainedDataEraseFailed().localizedDescription == RetainedDataEraseFailed.message)
    }

    @Test("no recorded owner never erases on its own; the signing-in uid becomes the owner", ProcessWideStateSerialized())
    func unknownOwnerNeverErases() async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let session = harness.make()

        try await session.prepareForSignIn(uid: "first-uid")

        #expect(harness.steps.isEmpty)
        #expect(PreferenceStore.dataOwnerUID() == "first-uid")
    }

    @Test("Sign Out, Delete Account and a gone account erase at once and keep no record", ProcessWideStateSerialized(), arguments: [
        SignOutReason.userRequested, .accountGone, .accountDeleted(AccountDeletionNotice(state: .alreadyRequested))
    ])
    func erasingReasons(reason: SignOutReason) async throws {
        let harness = Harness()
        defer { harness.tearDown() }
        PreferenceStore.saveDataOwnerUID("earlier-uid")
        let session = harness.make()

        try await session.signOut(reason: reason)

        #expect(harness.steps == ["auth", "listeners", "firestore", "preferences"])
        #expect(PreferenceStore.dataOwnerUID() == nil)
    }
}
