import Testing
@testable import Parentodo

@Suite("AuthError Additional")
struct AuthErrorAdditionalTests {

    @Test("noRootViewController description is non-nil")
    func noRootVCDescription() {
        #expect(AuthError.noRootViewController.errorDescription == "Unable to present sign-in")
    }

    @Test("missingGoogleToken description is non-nil")
    func googleTokenDescription() {
        #expect(AuthError.missingGoogleToken.errorDescription == "Google sign-in failed")
    }

    @Test("missingAppleToken description is non-nil")
    func appleTokenDescription() {
        #expect(AuthError.missingAppleToken.errorDescription == "Apple sign-in failed")
    }

    @Test("AuthError conforms to LocalizedError")
    func localizedErrorConformance() {
        let error: LocalizedError = AuthError.noRootViewController
        #expect(error.errorDescription != nil)
    }

    @Test("AuthError can be used as Error")
    func errorConformance() {
        let error: Error = AuthError.missingGoogleToken
        #expect(!error.localizedDescription.isEmpty)
    }

    @Test("all cases have distinct descriptions")
    func distinctDescriptions() {
        let descriptions = [
            AuthError.noRootViewController.errorDescription,
            AuthError.missingGoogleToken.errorDescription,
            AuthError.missingAppleToken.errorDescription
        ]
        let unique = Set(descriptions.compactMap { $0 })
        #expect(unique.count == 3)
    }
}
