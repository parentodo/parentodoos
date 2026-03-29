import SwiftUI
import AppTrackingTransparency

struct RootView: View {
    @Environment(AppState.self) private var appState

    let authRepository: AuthRepository
    let userRepository: UserRepository
    let familyRepository: FamilyRepositoryProtocol
    let geoRepository: GeoRepositoryProtocol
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
                OnboardingFlowView(userRepository: userRepository, familyRepository: familyRepository)
            case .tutorial:
                TutorialView()
            case .att:
                ATTPromptView(
                    userRepository: userRepository,
                    uid: appState.currentUserUID ?? ""
                )
            case .main:
                MainTabView(
                    authRepository: authRepository
                )
            }
        }
        .animation(.easeInOut(duration: 0.3), value: appState.currentFlow)
        .onChange(of: appState.currentFlow) { old, new in
            // Only reset on logout (from .main to .login)
            if old == .main && new == .login {
                loginViewModel = LoginViewModel(
                    authRepository: authRepository,
                    userRepository: userRepository,
                    geoRepository: geoRepository
                )
                hasCheckedSession = true
            }
        }
        .task {
            guard !hasCheckedSession else { return }
            hasCheckedSession = true

            let vm = LoginViewModel(
                authRepository: authRepository,
                userRepository: userRepository,
                geoRepository: geoRepository
            )
            loginViewModel = vm

            if let result = await vm.checkExistingSession() {
                guard !Task.isCancelled else { return }
                appState.currentUserUID = result.uid
                let onboarded = await userRepository.checkOnboarded(uid: result.uid)
                guard !Task.isCancelled else { return }
                if onboarded {
                    // Returning user — check ATT status too
                    if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
                        appState.currentFlow = .att
                    } else {
                        appState.currentFlow = .main
                    }
                } else {
                    appState.currentFlow = .onboarding
                }
            }
        }
    }
}
