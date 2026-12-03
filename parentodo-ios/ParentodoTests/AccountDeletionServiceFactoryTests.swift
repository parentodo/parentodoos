import Foundation
import Testing
@testable import Parentodo

/// Each deletion screen gets its own service. The re-login state (the Apple revocation and whether a re-login
/// already ran) belongs to one screen, so a later attempt must start from no re-login state.
@Suite("AccountDeletionServiceFactory")
@MainActor
struct AccountDeletionServiceFactoryTests {
    @Test("each screen gets a fresh service with no re-login state")
    func eachScreenGetsItsOwnService() async throws {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let session = MockSession(auth: auth)
        auth.stubbedSignInProvider = .apple
        let factory = AccountDeletionServiceFactory(
            authRepository: auth, userRepository: user, session: session
        )

        let first = factory.make()
        let second = factory.make()
        #expect(first !== second)

        #expect(try await first.requestDeletion(predicted: nil) == .needsReauthentication(.apple))
        let outcome = try await first.reauthenticateAndDelete(
            .apple(idToken: Data(), nonce: "nonce", authorizationCode: "code"), predicted: nil
        )
        #expect(outcome == .deleted(unshownNotice: nil))

        // The first screen's Apple revocation never reached the second screen.
        #expect(try await second.requestDeletion(predicted: nil) == .needsReauthentication(.apple))
        #expect(user.accountDeletionRequests == [.revoked])
    }
}
