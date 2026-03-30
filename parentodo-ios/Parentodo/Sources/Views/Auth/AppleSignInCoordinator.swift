import AuthenticationServices
import UIKit

/// Manages Apple Sign-In using ASAuthorizationController directly,
/// bypassing SignInWithAppleButton's SwiftUI lifecycle issues (#45).
///
/// SignInWithAppleButton's internal ASAuthorizationController can be deallocated
/// when SwiftUI re-renders the view (e.g., after logout → re-login), causing
/// onCompletion to never fire. This coordinator holds strong references to the
/// controller and delegate throughout the authorization flow.
@MainActor
final class AppleSignInCoordinator: NSObject {

    private var continuation: CheckedContinuation<ASAuthorization, Error>?
    private var anchor: ASPresentationAnchor?
    // Strong reference keeps the controller alive until the delegate fires.
    private var activeController: ASAuthorizationController?

    func signIn(hashedNonce: String) async throws -> ASAuthorization {
        anchor = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = hashedNonce

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        activeController = controller

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            controller.performRequests()
        }
    }
}

// MARK: - ASAuthorizationControllerDelegate

extension AppleSignInCoordinator: ASAuthorizationControllerDelegate {

    nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        Task { @MainActor in
            activeController = nil
            continuation?.resume(returning: authorization)
            continuation = nil
        }
    }

    nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        Task { @MainActor in
            activeController = nil
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}

// MARK: - ASAuthorizationControllerPresentationContextProviding

extension AppleSignInCoordinator: ASAuthorizationControllerPresentationContextProviding {

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated { anchor ?? ASPresentationAnchor() }
    }
}
