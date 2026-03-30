import Foundation

// MARK: - Magic Link & Password Fallback

extension LoginViewModel {

    // MARK: - Magic Link Flow

    func sendMagicLink(email: String) async {
        guard !isLoading else { return }
        guard email.contains("@") else {
            errorMessage = "Please enter a valid email address."
            return
        }
        isLoading = true
        errorMessage = nil
        emailFlowState = .sending

        do {
            try await authRepository.sendSignInLink(toEmail: email)
            pendingEmail = email
            savePendingEmail(email)
            emailFlowState = .waiting
            startResendCooldown()
        } catch {
            errorMessage = error.localizedDescription
            emailFlowState = .idle
        }
        isLoading = false
    }

    func handleMagicLink(url: URL) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        guard let email = loadPendingEmail() else {
            errorMessage = "The sign-in link has expired. Please try again."
            emailFlowState = .idle
            isLoading = false
            return
        }

        do {
            let result = try await authRepository.signInWithEmailLink(
                email: email, link: url.absoluteString
            )
            try await completeAuth(result)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func resendMagicLink() async {
        guard !resendCooldownActive else { return }
        await sendMagicLink(email: pendingEmail)
    }

    // MARK: - Password Fallback

    func showPasswordFallback() {
        emailFlowState = .passwordFallback
    }

    func hidePasswordFallback() {
        emailFlowState = .waiting
    }

    func passwordFallbackSignIn(email: String, password: String) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        do {
            let result = try await authRepository.signInWithEmail(
                email: email, password: password
            )
            try await completeAuth(result)
        } catch let error as NSError where error.code == 17011 {
            // User not found -- try creating account
            do {
                let result = try await authRepository.createAccountWithEmail(
                    email: email, password: password
                )
                try await completeAuth(result)
            } catch {
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func resetToIdle() {
        emailFlowState = .idle
        pendingEmail = ""
        cooldownTask?.cancel()
        resendCooldownActive = false
        errorMessage = nil
        clearPendingEmail()
    }
}
