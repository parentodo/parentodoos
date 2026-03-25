import SwiftUI
import AppTrackingTransparency

struct RootView: View {
    @Environment(AppState.self) private var appState

    private let authRepository = AuthRepository()
    private let userRepository = UserRepository()
    @State private var loginViewModel: LoginViewModel?
    @State private var hasCheckedSession = false

    var body: some View {
        Group {
            switch appState.currentFlow {
            case .splash:
                SplashView()
            case .start:
                StartView()
            case .login:
                if let vm = loginViewModel {
                    LoginView(viewModel: vm, authRepository: authRepository)
                }
            case .onboarding:
                OnboardingFlowView()
            case .tutorial:
                TutorialView()
            case .att:
                ATTPromptView(
                    userRepository: userRepository,
                    uid: appState.currentUserUID ?? ""
                )
            case .main:
                MainTabView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: appState.currentFlow)
        .task {
            guard !hasCheckedSession else { return }
            hasCheckedSession = true

            let vm = LoginViewModel(
                authRepository: authRepository,
                userRepository: userRepository
            )
            loginViewModel = vm

            // Read current ATT status from system to avoid overwriting prior consent
            let attStatus: String = switch ATTrackingManager.trackingAuthorizationStatus {
            case .authorized: "authorized"
            case .denied: "denied"
            case .restricted: "restricted"
            case .notDetermined: "notDetermined"
            @unknown default: "unknown"
            }

            if let result = await vm.checkExistingSession(currentATTStatus: attStatus) {
                appState.currentUserUID = result.uid
                appState.currentFlow = .main
            }
        }
    }
}
