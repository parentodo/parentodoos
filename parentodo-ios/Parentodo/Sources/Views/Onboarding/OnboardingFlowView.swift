import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState = OnboardingState()
    @State private var isCreatingFamily = false
    let userRepository: UserRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd"
        return f
    }()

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
                        guard !isCreatingFamily else { return }
                        guard let uid = appState.currentUserUID else { return }
                        isCreatingFamily = true
                        let childInputs = onboardingState.children.map { child in
                            ChildInput(
                                name: child.name,
                                gender: child.gender.rawValue,
                                birthDate: Self.dateFormatter.date(from: child.birthday) ?? Date()
                            )
                        }
                        Task {
                            do {
                                _ = try await familyRepository.createFamily(
                                    userId: uid,
                                    memberName: "",
                                    gender: "",
                                    birthDate: nil,
                                    children: childInputs
                                )
                                try await userRepository.setOnboarded(uid: uid)
                                appState.currentFlow = .tutorial
                            } catch {
                                isCreatingFamily = false
                                CrashLogger.recordError(error, context: ["action": "createFamily"])
                            }
                        }
                    }
                }
            }
        }
    }
}
