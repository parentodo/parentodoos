import Foundation
import Testing
@testable import Parentodo

@Suite("AccountDeletionViewModel")
@MainActor
struct AccountDeletionViewModelTests {
    private struct Failure: Error {}

    @MainActor
    private final class SUT {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let appState = AppState()
        let session: MockSession
        let viewModel: AccountDeletionViewModel

        init(provider: AccountSignInProvider = .emailPassword) {
            session = MockSession(auth: auth)
            auth.stubbedSignInProvider = provider
            appState.currentFlow = .main
            appState.currentUserUID = "uid"
            viewModel = AccountDeletionViewModel(
                service: AccountDeletionService(authRepository: auth, userRepository: user, session: session),
                appState: appState
            )
        }

        var isAtLogin: Bool { appState.currentFlow == .login && appState.currentUserUID == nil }
    }

    @Test("a fresh sign-in deletes at once: token refreshed, account deleted, signed out, login shown")
    func deletesWithoutReauthentication() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.completed([.lastParent]))]

        await sut.viewModel.confirmDeletion(prediction: .lastParent)

        #expect(sut.auth.sessionValidationCount == 1)
        #expect(sut.user.accountDeletionRequests == [.notApple])
        #expect(sut.auth.reauthentications.isEmpty)
        #expect(sut.session.reasons == [
            .accountDeleted(AccountDeletionNotice(state: .deleted, familyCases: [.lastParent]))
        ])
        #expect(sut.isAtLogin)
    }

    @Test("an inProgress reply signs out with the finishing-soon notice")
    func inProgressSignsOut() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.inProgress([.shared]))]

        await sut.viewModel.confirmDeletion(prediction: .shared)

        #expect(sut.session.reasons == [
            .accountDeleted(AccountDeletionNotice(state: .finishingSoon, familyCases: [.shared]))
        ])
        #expect(sut.isAtLogin)
    }

    @Test("a stale sign-in asks for the password, then deletes after the interactive re-login")
    func staleSignInReauthenticatesWithPassword() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.reauthenticationRequired), .success(.completed([]))]

        await sut.viewModel.confirmDeletion(prediction: .noFamily)

        #expect(sut.viewModel.phase == .needsReauthentication(.emailPassword))
        #expect(sut.session.reasons.isEmpty)
        #expect(!sut.isAtLogin)

        await sut.viewModel.reauthenticate(password: "secret", prediction: .noFamily)

        #expect(sut.auth.reauthentications == ["password"])
        #expect(sut.auth.sessionValidationCount == 2, "the token is refreshed again so the server sees the new auth_time")
        #expect(sut.user.accountDeletionRequests == [.notApple, .notApple])
        #expect(sut.isAtLogin)
    }

    @Test("a Google user re-authenticates through the interactive sign-in")
    func googleReauthenticates() async {
        let sut = SUT(provider: .google)
        sut.user.accountDeletionResponses = [.success(.reauthenticationRequired), .success(.completed([]))]

        await sut.viewModel.confirmDeletion(prediction: .noFamily)
        #expect(sut.viewModel.phase == .needsReauthentication(.google))
        await sut.viewModel.reauthenticateWithGoogle(presenting: NSObject(), prediction: .noFamily)

        #expect(sut.auth.reauthentications == ["google"])
        #expect(sut.isAtLogin)
    }

    @Test("the server refusing again after a re-login is an error, not a loop")
    func secondRefusalStops() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.reauthenticationRequired), .success(.reauthenticationRequired)]

        await sut.viewModel.confirmDeletion(prediction: .noFamily)
        await sut.viewModel.reauthenticate(password: "secret", prediction: .noFamily)

        #expect(sut.viewModel.errorMessage != nil)
        #expect(sut.viewModel.phase == .needsReauthentication(.emailPassword))
        #expect(sut.session.reasons.isEmpty)
    }

    @Test("an Apple user signs in with Apple before anything is sent, every time")
    func appleAlwaysReauthenticatesFirst() async {
        let sut = SUT(provider: .apple)

        await sut.viewModel.confirmDeletion(prediction: .noFamily)

        #expect(sut.viewModel.phase == .needsReauthentication(.apple))
        #expect(sut.user.accountDeletionRequests.isEmpty)
    }

    @Test("an Apple user's token is revoked before the request, which reports it")
    func appleRevokesThenDeletes() async {
        let sut = SUT(provider: .apple)

        await sut.viewModel.confirmDeletion(prediction: .noFamily)
        await sut.viewModel.reauthenticateWithApple(
            idToken: Data("id".utf8), nonce: "nonce", authorizationCode: "code", prediction: .noFamily
        )

        #expect(sut.auth.reauthentications == ["apple"])
        #expect(sut.auth.appleRevocationAttempts == 1)
        #expect(sut.user.accountDeletionRequests == [.revoked])
        #expect(sut.isAtLogin)
    }

    @Test("a failed Apple revocation is retried once and never blocks the deletion")
    func appleRevocationFailureDoesNotBlock() async {
        let sut = SUT(provider: .apple)
        sut.auth.appleRevocationErrors = [Failure(), Failure()]

        await sut.viewModel.confirmDeletion(prediction: .noFamily)
        await sut.viewModel.reauthenticateWithApple(
            idToken: Data("id".utf8), nonce: "nonce", authorizationCode: "code", prediction: .noFamily
        )

        #expect(sut.auth.appleRevocationAttempts == 2)
        #expect(sut.user.accountDeletionRequests == [.failed])
        #expect(sut.isAtLogin)
    }

    @Test("an Apple revocation that succeeds on the retry is reported as revoked")
    func appleRevocationRetrySucceeds() async {
        let sut = SUT(provider: .apple)
        sut.auth.appleRevocationErrors = [Failure()]

        await sut.viewModel.confirmDeletion(prediction: .noFamily)
        await sut.viewModel.reauthenticateWithApple(
            idToken: Data("id".utf8), nonce: "nonce", authorizationCode: "code", prediction: .noFamily
        )

        #expect(sut.auth.appleRevocationAttempts == 2)
        #expect(sut.user.accountDeletionRequests == [.revoked])
    }

    @Test("a failed request keeps the user signed in on the confirm screen with an error")
    func requestFailureKeepsSession() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.failure(Failure())]

        await sut.viewModel.confirmDeletion(prediction: .noFamily)

        #expect(sut.viewModel.phase == .confirming)
        #expect(sut.viewModel.errorMessage != nil)
        #expect(sut.session.reasons.isEmpty)
        #expect(!sut.isAtLogin)
    }

    @Test("a failed re-login keeps asking, with an error, and sends nothing")
    func reauthenticationFailureKeepsAsking() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.reauthenticationRequired)]
        await sut.viewModel.confirmDeletion(prediction: .noFamily)
        sut.auth.stubbedReauthenticationError = Failure()

        await sut.viewModel.reauthenticate(password: "wrong", prediction: .noFamily)

        #expect(sut.viewModel.phase == .needsReauthentication(.emailPassword))
        #expect(sut.viewModel.errorMessage != nil)
        #expect(sut.user.accountDeletionRequests.count == 1)
    }

    @Test("once the server has deleted the account, a failed local sign-out still ends at the login notice")
    func signOutFailureStillShowsLogin() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.completed([]))]
        sut.session.signOutError = Failure()

        await sut.viewModel.confirmDeletion(prediction: .noFamily)

        #expect(sut.isAtLogin)
        #expect(sut.appState.accountDeletionNotice == AccountDeletionNotice(state: .deleted))
    }

    @Test("a family the screen could not predict is flagged in the notice")
    func unpredictedFamilyIsFlagged() async {
        let sut = SUT()
        sut.user.accountDeletionResponses = [.success(.completed([.lastParent, .shared]))]

        await sut.viewModel.confirmDeletion(prediction: .lastParent)

        #expect(sut.session.reasons == [.accountDeleted(AccountDeletionNotice(
            state: .deleted, familyCases: [.lastParent, .shared], includesUnpredictedFamily: true
        ))])
    }
}
