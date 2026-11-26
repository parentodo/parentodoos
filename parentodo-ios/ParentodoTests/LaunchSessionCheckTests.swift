import Foundation
import Testing
@testable import Parentodo

/// Review r1 B1: the launch check signs out (and erases the device, dropping unsynced writes) only on a
/// definitive answer that the session is over. A network or other transient failure keeps the session and the
/// offline queue, as an unreadable fence already does.
@Suite("Launch session check")
@MainActor
struct LaunchSessionCheckTests {
    private static let result = AuthResult(
        uid: "launch-uid", email: "parent@example.com", displayName: nil, photoURL: nil, providerID: "password"
    )

    private struct SUT {
        let viewModel: LoginViewModel
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let session: MockSession

        @MainActor
        init(validationError: Error) {
            session = MockSession(auth: auth)
            auth.stubbedCurrentAuthResult = LaunchSessionCheckTests.result
            auth.stubbedSessionValidationError = validationError
            viewModel = LoginViewModel(
                authRepository: auth, userRepository: user, geoRepository: MockGeoRepository(), session: session
            )
        }
    }

    @Test("an offline launch keeps the session and erases nothing")
    func offlineLaunchKeepsTheSession() async {
        let sut = SUT(validationError: URLError(.notConnectedToInternet))

        let resumed = await sut.viewModel.checkExistingSession()

        #expect(resumed?.uid == Self.result.uid)
        #expect(sut.session.reasons.isEmpty)
    }

    @Test("a Firebase Auth network error at launch keeps the session and erases nothing")
    func authNetworkErrorKeepsTheSession() async {
        let sut = SUT(validationError: NSError(domain: "FIRAuthErrorDomain", code: 17020))

        let resumed = await sut.viewModel.checkExistingSession()

        #expect(resumed?.uid == Self.result.uid)
        #expect(sut.session.reasons.isEmpty)
    }

    @Test("a definitive end of the session at launch signs out")
    func endedSessionSignsOut() async {
        let sut = SUT(validationError: SessionEnded())

        let resumed = await sut.viewModel.checkExistingSession()

        #expect(resumed == nil)
        #expect(sut.session.reasons == [.sessionInvalid])
    }

    @Test("only Firebase Auth's account-gone and token-revoked codes end the session", arguments: [
        (17011, true), (17005, true), (17017, true), (17021, true), (17020, false), (17010, false)
    ])
    func endsSessionCodes(code: Int, ends: Bool) {
        #expect(AuthRepository.endsSession(NSError(domain: "FIRAuthErrorDomain", code: code)) == ends)
    }

    @Test("an error from outside Firebase Auth never ends the session")
    func foreignErrorsDoNotEndTheSession() {
        #expect(!AuthRepository.endsSession(URLError(.notConnectedToInternet)))
    }
}
