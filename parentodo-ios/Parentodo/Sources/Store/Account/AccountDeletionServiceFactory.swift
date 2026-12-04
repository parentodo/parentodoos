import Foundation

/// Makes one AccountDeletionService per deletion screen. The service keeps the re-login state for one
/// screen (the Apple revocation and whether a re-login already ran), so screens must not share it.
@MainActor
struct AccountDeletionServiceFactory {
    private let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let session: SessionSigningOut

    init(
        authRepository: AuthRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        session: SessionSigningOut
    ) {
        self.authRepository = authRepository
        self.userRepository = userRepository
        self.session = session
    }

    func make() -> AccountDeletionService {
        AccountDeletionService(
            authRepository: authRepository, userRepository: userRepository, session: session
        )
    }
}
