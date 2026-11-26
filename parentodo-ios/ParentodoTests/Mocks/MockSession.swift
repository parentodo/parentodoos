import Foundation
@testable import Parentodo

/// Signs out of the mock auth repository, the way the real Session does, and records why.
@MainActor
final class MockSession: SessionSigningOut {
    let auth: MockAuthRepository
    private(set) var reasons: [SignOutReason] = []

    init(auth: MockAuthRepository = MockAuthRepository()) {
        self.auth = auth
    }

    var signOutError: Error?

    func signOut(reason: SignOutReason) async throws {
        reasons.append(reason)
        if let signOutError { throw signOutError }
        try auth.signOut()
    }

    private(set) var preparedUIDs: [String] = []
    var prepareError: Error?

    func prepareForSignIn(uid: String) async throws {
        preparedUIDs.append(uid)
        if let prepareError { throw prepareError }
    }
}
