import Foundation
import Testing
@testable import Parentodo

/// A uid whose account deletion was requested keeps a valid token for up to an hour. Sign-in and
/// launch read the fence first and sign that uid out with the deletion notice (design 3.5, S2).
@Suite("LoginViewModel account deletion fence")
@MainActor
struct LoginViewModelAccountDeletionTests {
    private struct FenceReadFailure: Error {}

    private static let result = AuthResult(
        uid: "fenced-uid", email: "parent@example.com", displayName: nil, photoURL: nil, providerID: "password"
    )

    private struct SUT {
        let viewModel: LoginViewModel
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let session: MockSession

        @MainActor
        init(fenced: Bool) {
            session = MockSession(auth: auth)
            user.stubbedAccountDeletionRequested = fenced
            auth.stubbedSignInResult = LoginViewModelAccountDeletionTests.result
            auth.stubbedCurrentAuthResult = LoginViewModelAccountDeletionTests.result
            viewModel = LoginViewModel(signIn: SignInService(
                authRepository: auth, userRepository: user, geoRepository: MockGeoRepository(), session: session
            ))
        }
    }

    @Test("a fenced sign-in signs out with the deletion notice and writes no user document")
    func fencedSignInSignsOut() async {
        let sut = SUT(fenced: true)

        await sut.viewModel.signInWithEmail(email: "parent@example.com", password: "password", isNewAccount: false)

        #expect(sut.session.reasons == [.accountDeleted(AccountDeletionNotice(state: .alreadyRequested))])
        #expect(!sut.user.createOrUpdateUserCalled)
        #expect(!sut.viewModel.isAuthenticated)
    }

    @Test("finalizeUser reports a fenced account as AccountDeletionRequested")
    func finalizeUserThrowsTheTypedError() async {
        let sut = SUT(fenced: true)

        await #expect(throws: AccountDeletionRequested.self) {
            try await sut.viewModel.signIn.finalize(Self.result)
        }
    }

    @Test("a fenced session at launch is signed out, not resumed")
    func fencedLaunchIsNotResumed() async {
        let sut = SUT(fenced: true)

        let resumed = await sut.viewModel.checkExistingSession()

        #expect(resumed == nil)
        #expect(sut.session.reasons == [.accountDeleted(AccountDeletionNotice(state: .alreadyRequested))])
        #expect(!sut.viewModel.isAuthenticated)
    }

    @Test("a fenced account stays signed out of the view model even when the sign-out itself fails")
    func fencedLaunchWithFailingSignOut() async {
        let sut = SUT(fenced: true)
        sut.auth.stubbedError = FenceReadFailure()
        sut.auth.stubbedSessionValidationError = nil

        await #expect(throws: AccountDeletionRequested.self) {
            try await sut.viewModel.signIn.finalize(Self.result)
        }
        sut.viewModel.authResult = Self.result
        await sut.viewModel.signInWithEmail(email: "parent@example.com", password: "password", isNewAccount: false)
        #expect(!sut.viewModel.isAuthenticated)
    }

    @Test("a fenced email link signs the view model out of an earlier sign-in", ProcessWideStateSerialized())
    func fencedEmailLinkClearsEarlierSignIn() async throws {
        defer { PreferenceStore.clearPendingSignInEmail() }
        PreferenceStore.savePendingSignInEmail("parent@example.com")
        let sut = SUT(fenced: true)
        sut.viewModel.authResult = Self.result

        await sut.viewModel.handleMagicLink(url: try #require(URL(string: "https://example.test/link")))

        #expect(!sut.viewModel.isAuthenticated)
    }

    @Test("a fenced password fallback signs the view model out of an earlier sign-in")
    func fencedPasswordFallbackClearsEarlierSignIn() async {
        let sut = SUT(fenced: true)
        sut.viewModel.authResult = Self.result

        await sut.viewModel.passwordFallbackSignIn(email: "parent@example.com", password: "password")

        #expect(!sut.viewModel.isAuthenticated)
    }

    @Test("an account with no fence signs in as before")
    func unfencedSignInProceeds() async {
        let sut = SUT(fenced: false)

        await sut.viewModel.signInWithEmail(email: "parent@example.com", password: "password", isNewAccount: false)

        #expect(sut.session.reasons.isEmpty)
        #expect(sut.user.createOrUpdateUserCalled)
        #expect(sut.viewModel.isAuthenticated)
    }

    @Test("when the fence cannot be read at launch the session resumes, as it does offline")
    func unreadableFenceAtLaunchResumes() async {
        let sut = SUT(fenced: false)
        sut.user.stubbedAccountDeletionCheckError = FenceReadFailure()

        let resumed = await sut.viewModel.checkExistingSession()

        #expect(resumed?.uid == Self.result.uid)
        #expect(sut.session.reasons.isEmpty)
    }
}
