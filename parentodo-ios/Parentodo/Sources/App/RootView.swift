import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Group {
            switch appState.currentFlow {
            case .splash:
                SplashView()
            case .start:
                StartView()
            case .onboarding:
                OnboardingFlowView()
            case .tutorial:
                TutorialView()
            case .main:
                MainTabView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: appState.currentFlow)
    }
}
