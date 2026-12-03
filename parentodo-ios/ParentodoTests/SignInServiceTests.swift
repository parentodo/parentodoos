import Foundation
import Testing
@testable import Parentodo

/// Each sign-in path through SignInService: the repository call it makes, the session it prepares, the user
/// document it writes, and the deletion fence every path shares (guide park design 4, S3c).
@Suite("SignInService paths")
@MainActor
struct SignInServiceTests {
    private struct UserNotFound: Error {}

    private static let result = AuthResult(
        uid: "signin-uid", email: "parent@example.com", displayName: nil, photoURL: nil, providerID: "password"
    )

    @MainActor
    private final class SUT {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let session: MockSession
        let service: SignInService

        init(fenced: Bool = false) {
            session = MockSession(auth: auth)
            auth.stubbedSignInResult = SignInServiceTests.result
            user.stubbedAccountDeletionRequested = fenced
            service = SignInService(authRepository: auth, userRepository: user, session: session)
        }

        var finalized: Bool {
            session.preparedUIDs == [SignInServiceTests.result.uid] && user.createOrUpdateUserCalled
        }
    }

    enum Path: String, CaseIterable, Sendable {
        case google, apple, emailPassword, emailLink
    }

    private func signIn(_ path: Path, _ sut: SUT) async throws -> AuthResult? {
        switch path {
        case .google:
            return try await sut.service.signInWithGoogle(presenting: NSObject())
        case .apple:
            let nonce = try #require(sut.service.beginAppleSignIn())
            return try await sut.service.signInWithApple(idToken: Data("token".utf8), nonce: nonce.raw)
        case .emailPassword:
            return try await sut.service.signInWithEmail(
                email: "parent@example.com", password: "password", isNewAccount: false
            )
        case .emailLink:
            try await sut.service.sendSignInLink(toEmail: "parent@example.com")
            return try await sut.service.signInWithEmailLink(try #require(URL(string: "https://example.test/link")))
        }
    }

    @Test("Google signs in through the repository and finalizes the user")
    func googleSignIn() async throws {
        let sut = SUT()

        let signedIn = try await signIn(.google, sut)

        #expect(signedIn?.uid == Self.result.uid)
        #expect(sut.auth.signInCalls == ["google"])
        #expect(sut.finalized)
    }

    @Test("Apple takes the nonce out of the repository and signs in with its raw half")
    func appleSignIn() async throws {
        let sut = SUT()

        let nonce = try #require(sut.service.beginAppleSignIn())
        let signedIn = try await sut.service.signInWithApple(idToken: Data("token".utf8), nonce: nonce.raw)

        #expect(nonce == AppleNonce(hashed: "hashed-test-nonce", raw: "test-nonce"))
        #expect(sut.auth.currentRawNonce() == nil)
        #expect(signedIn.uid == Self.result.uid)
        #expect(sut.auth.signInCalls == ["apple:test-nonce"])
        #expect(sut.finalized)
    }

    @Test("email and password signs in, or creates the account when asked")
    func emailPasswordSignIn() async throws {
        let existing = SUT()
        let created = SUT()

        _ = try await existing.service.signInWithEmail(email: "a@b.com", password: "pw", isNewAccount: false)
        _ = try await created.service.signInWithEmail(email: "a@b.com", password: "pw", isNewAccount: true)

        #expect(existing.auth.signInCalls == ["email:a@b.com"])
        #expect(created.auth.signInCalls == ["createAccount:a@b.com"])
        #expect(existing.finalized && created.finalized)
    }

    @Test("the password form behind the link creates the account when none exists", ProcessWideStateSerialized())
    func passwordFallbackCreatesMissingAccount() async throws {
        defer { PreferenceStore.clearPendingSignInEmail() }
        PreferenceStore.savePendingSignInEmail("a@b.com")
        let sut = SUT()
        sut.auth.stubbedSignInWithEmailError = NSError(domain: "FIRAuthErrorDomain", code: 17011)

        let signedIn = try await sut.service.signInOrCreateAccount(email: "a@b.com", password: "pw")

        #expect(signedIn.uid == Self.result.uid)
        #expect(sut.auth.signInCalls == ["email:a@b.com", "createAccount:a@b.com"])
        #expect(PreferenceStore.pendingSignInEmail() == nil)
    }

    @Test("a wrong password behind the link creates no account", ProcessWideStateSerialized())
    func passwordFallbackKeepsOtherErrors() async {
        defer { PreferenceStore.clearPendingSignInEmail() }
        let sut = SUT()
        sut.auth.stubbedSignInWithEmailError = NSError(domain: "FIRAuthErrorDomain", code: 17009)

        await #expect(throws: NSError.self) {
            _ = try await sut.service.signInOrCreateAccount(email: "a@b.com", password: "wrong")
        }

        #expect(sut.auth.signInCalls == ["email:a@b.com"])
    }

    @Test("an email link signs in with the address this device sent it to, then forgets it", ProcessWideStateSerialized())
    func emailLinkSignIn() async throws {
        defer { PreferenceStore.clearPendingSignInEmail() }
        let sut = SUT()

        try await sut.service.sendSignInLink(toEmail: "parent@example.com")
        #expect(PreferenceStore.pendingSignInEmail() == "parent@example.com")
        let signedIn = try await sut.service.signInWithEmailLink(try #require(URL(string: "https://example.test/link")))

        #expect(signedIn?.uid == Self.result.uid)
        #expect(sut.auth.signInCalls == ["emailLink:parent@example.com"])
        #expect(sut.finalized)
        #expect(PreferenceStore.pendingSignInEmail() == nil)
    }

    @Test("an email link with no pending address signs nothing in", ProcessWideStateSerialized())
    func emailLinkWithoutPendingAddress() async throws {
        PreferenceStore.clearPendingSignInEmail()
        let sut = SUT()

        let signedIn = try await sut.service.signInWithEmailLink(try #require(URL(string: "https://example.test/link")))

        #expect(signedIn == nil)
        #expect(sut.auth.signInCalls.isEmpty)
        #expect(sut.session.preparedUIDs.isEmpty)
    }

    @Test("every path refuses a fenced account and signs out with the deletion notice",
          ProcessWideStateSerialized(), arguments: Path.allCases)
    func everyPathRefusesFencedAccount(_ path: Path) async {
        defer { PreferenceStore.clearPendingSignInEmail() }
        let sut = SUT(fenced: true)

        await #expect(throws: AccountDeletionRequested.self) { _ = try await signIn(path, sut) }

        #expect(sut.session.reasons == [.accountDeleted(AccountDeletionNotice(state: .alreadyRequested))])
        #expect(!sut.user.createOrUpdateUserCalled)
    }

    @Test("a session that cannot be prepared signs out as invalid on every path",
          ProcessWideStateSerialized(), arguments: Path.allCases)
    func everyPathSignsOutWhenPrepareFails(_ path: Path) async {
        defer { PreferenceStore.clearPendingSignInEmail() }
        let sut = SUT()
        sut.session.prepareError = UserNotFound()

        await #expect(throws: UserNotFound.self) { _ = try await signIn(path, sut) }

        #expect(sut.session.reasons == [.sessionInvalid])
        #expect(!sut.user.createOrUpdateUserCalled)
    }

    @Test("the route after sign-in: onboarding, then Home")
    func destinationAfterSignIn() async {
        let sut = SUT()
        #expect(await sut.service.destination(afterSignInOf: "uid") == .onboarding)

        sut.user.stubbedOnboarded = true
        #expect(await sut.service.destination(afterSignInOf: "uid") == .main)
    }

    @Test("the launch route reads onboarding from the user document")
    func isOnboardedReadsTheUserDocument() async {
        let sut = SUT()
        #expect(await sut.service.isOnboarded(uid: "uid") == false)

        sut.user.stubbedOnboarded = true
        #expect(await sut.service.isOnboarded(uid: "uid") == true)
        #expect(sut.user.checkOnboardedUIDs == ["uid", "uid"])
    }
}
