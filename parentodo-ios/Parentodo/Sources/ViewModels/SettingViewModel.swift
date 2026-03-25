import Foundation
import Observation

@Observable @MainActor
final class SettingViewModel {
    private let authRepository: AuthRepositoryProtocol
    private let appState: AppState

    var showLogoutConfirmation = false
    var logoutError: String?
    var isLoggingOut = false

    init(authRepository: AuthRepositoryProtocol, appState: AppState) {
        self.authRepository = authRepository
        self.appState = appState
    }

    func performLogout() async {
        guard !isLoggingOut else { return }
        isLoggingOut = true
        defer { isLoggingOut = false }

        do {
            try authRepository.signOut()
            appState.pendingMagicLinkURL = nil
            appState.currentUserUID = nil
            appState.currentFlow = .login
        } catch {
            logoutError = error.localizedDescription
        }
    }
}
