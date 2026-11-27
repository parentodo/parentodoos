import Foundation
import Testing
@testable import Parentodo

/// Each re-login method AccountDeletionService accepts when the server asks for a fresh sign-in: password,
/// Google, Apple (with the token revocation) and the emailed link (guide park design 4, S3d).
@Suite("AccountDeletionService re-login methods")
@MainActor
struct AccountDeletionServiceTests {
    private struct Failure: Error {}

    @MainActor
    private final class SUT {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let session: MockSession
        let service: AccountDeletionService

        init(provider: AccountSignInProvider) {
            session = MockSession(auth: auth)
            auth.stubbedSignInProvider = provider
            service = AccountDeletionService(authRepository: auth, userRepository: user, session: session)
        }

        var signedOutDeleted: Bool {
            session.reasons == [.accountDeleted(AccountDeletionNotice(state: .deleted, familyCases: [.lastParent]))]
        }
    }

    private static let staleThenDeleted: [Result<AccountDeletionResponse, Error>] = [
        .success(.reauthenticationRequired), .success(.completed([.lastParent]))
    ]

    @Test("password: the stale sign-in asks for it, then the account is deleted")
    func passwordReauthentication() async throws {
        let sut = SUT(provider: .emailPassword)
        sut.user.accountDeletionResponses = Self.staleThenDeleted

        #expect(try await sut.service.requestDeletion(predicted: .lastParent) == .needsReauthentication(.emailPassword))
        let outcome = try await sut.service.reauthenticateAndDelete(.password("pw"), predicted: .lastParent)

        #expect(outcome == .deleted(unshownNotice: nil))
        #expect(sut.auth.reauthentications == ["password"])
        #expect(sut.user.accountDeletionRequests == [.notApple, .notApple])
        #expect(sut.signedOutDeleted)
    }

    @Test("Google: the stale sign-in asks for it, then the account is deleted")
    func googleReauthentication() async throws {
        let sut = SUT(provider: .google)
        sut.user.accountDeletionResponses = Self.staleThenDeleted

        #expect(try await sut.service.requestDeletion(predicted: .lastParent) == .needsReauthentication(.google))
        let outcome = try await sut.service.reauthenticateAndDelete(.google(presenting: NSObject()), predicted: .lastParent)

        #expect(outcome == .deleted(unshownNotice: nil))
        #expect(sut.auth.reauthentications == ["google"])
        #expect(sut.signedOutDeleted)
    }

    @Test("Apple: the re-login comes first, revokes the token, and the server hears it was revoked")
    func appleReauthentication() async throws {
        let sut = SUT(provider: .apple)
        sut.user.accountDeletionResponses = [.success(.completed([.lastParent]))]

        #expect(try await sut.service.requestDeletion(predicted: .lastParent) == .needsReauthentication(.apple))
        #expect(sut.user.accountDeletionRequests.isEmpty)
        let nonce = try #require(sut.service.beginAppleReauth())
        let outcome = try await sut.service.reauthenticateAndDelete(
            .apple(idToken: Data("token".utf8), nonce: nonce.raw, authorizationCode: "code"), predicted: .lastParent
        )

        #expect(outcome == .deleted(unshownNotice: nil))
        #expect(sut.auth.reauthentications == ["apple"])
        #expect(sut.auth.appleRevocationAttempts == 1)
        #expect(sut.user.accountDeletionRequests == [.revoked])
        #expect(sut.signedOutDeleted)
    }

    @Test("email link: sending marks the pending re-login, the returning link clears it, the next confirm deletes",
          ProcessWideStateSerialized())
    func emailLinkReauthentication() async throws {
        defer { PreferenceStore.setAccountDeletionReauthPending(false) }
        let sut = SUT(provider: .emailPassword)
        sut.user.accountDeletionResponses = Self.staleThenDeleted
        let link = try #require(URL(string: "https://example.test/auth/action?oobCode=abc"))

        #expect(try await sut.service.requestDeletion(predicted: .lastParent) == .needsReauthentication(.emailPassword))
        try await sut.service.sendReauthenticationLink()
        #expect(sut.auth.reauthenticationLinkSent)
        #expect(PreferenceStore.accountDeletionReauthPending())
        try await sut.service.completeLinkReauthentication(link)
        #expect(!PreferenceStore.accountDeletionReauthPending())
        #expect(sut.session.reasons.isEmpty)
        let outcome = try await sut.service.requestDeletion(predicted: .lastParent)

        #expect(outcome == .deleted(unshownNotice: nil))
        #expect(sut.auth.reauthentications == ["emailLink"])
        #expect(sut.signedOutDeleted)
    }

    @Test("a failed re-login on any method reads as ReauthenticationFailed and deletes nothing",
          arguments: ["password", "google", "apple"])
    func failedReauthentication(_ method: String) async {
        let sut = SUT(provider: .emailPassword)
        sut.auth.stubbedReauthenticationError = Failure()
        let reauthentication: AccountDeletionService.Reauthentication = switch method {
        case "password": .password("pw")
        case "google": .google(presenting: NSObject())
        default: .apple(idToken: Data(), nonce: "n", authorizationCode: "code")
        }

        await #expect(throws: AccountDeletionService.ReauthenticationFailed.self) {
            _ = try await sut.service.reauthenticateAndDelete(reauthentication, predicted: nil)
        }

        #expect(sut.user.accountDeletionRequests.isEmpty)
        #expect(sut.session.reasons.isEmpty)
    }

    @Test("a second re-login request right after one is refused")
    func secondReauthenticationIsRefused() async {
        let sut = SUT(provider: .emailPassword)
        sut.user.accountDeletionResponses = [.success(.reauthenticationRequired)]

        await #expect(throws: AccountDeletionService.ReauthenticationRefused.self) {
            _ = try await sut.service.reauthenticateAndDelete(.password("pw"), predicted: nil)
        }
    }

    @Test("a second re-login request right after the email-link re-login is refused", ProcessWideStateSerialized())
    func secondReauthenticationAfterLinkIsRefused() async throws {
        defer { PreferenceStore.setAccountDeletionReauthPending(false) }
        let sut = SUT(provider: .emailPassword)
        sut.user.accountDeletionResponses = [.success(.reauthenticationRequired)]

        try await sut.service.completeLinkReauthentication(try #require(URL(string: "https://example.test/link")))

        await #expect(throws: AccountDeletionService.ReauthenticationRefused.self) {
            _ = try await sut.service.requestDeletion(predicted: nil)
        }
    }

    @Test("a failed local sign-out hands the notice back to the screen")
    func failedSignOutReturnsTheNotice() async throws {
        let sut = SUT(provider: .emailPassword)
        sut.user.accountDeletionResponses = [.success(.inProgress([.shared]))]
        sut.session.signOutError = Failure()

        let outcome = try await sut.service.requestDeletion(predicted: .lastParent)

        #expect(outcome == .deleted(unshownNotice: AccountDeletionNotice(
            state: .finishingSoon, familyCases: [.shared], includesUnpredictedFamily: true
        )))
    }
}
