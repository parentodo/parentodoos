import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState = OnboardingState()
    let userRepository: UserRepositoryProtocol

    var body: some View {
        NavigationStack {
            Group {
                switch onboardingState.step {
                case .childCount:
                    ChildCountView(state: onboardingState) {
                        appState.currentFlow = .start
                    }
                case .childProfile:
                    ChildProfileView(state: onboardingState) {
                        onboardingState.step = .childCount
                    }
                case .todoSetSelection:
                    TodoSetSelectionView(state: onboardingState) {
                        onboardingState.step = .childProfile
                        onboardingState.currentChildIndex = max(0, onboardingState.currentChildIndex - 1)
                        if !onboardingState.children.isEmpty {
                            onboardingState.children.removeLast()
                        }
                    } onComplete: {
                        guard let uid = appState.currentUserUID else { return }
                        Task {
                            try? await userRepository.setOnboarded(uid: uid)
                        }
                        appState.currentFlow = .tutorial
                    }
                }
            }
        }
    }
}
