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
    @State private var resolvedInvite: Invite?
    @State private var joinInviteError: String?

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
                OnboardingFlowView(
                    userRepository: userRepository,
                    familyRepository: familyRepository,
                    inviteToken: resolvedInvite?.token,
                    inviteFamilyId: resolvedInvite?.familyId
                )
            case .tutorial:
                TutorialView()
            case .att:
                ATTPromptView(
                    userRepository: userRepository,
                    uid: appState.currentUserUID ?? ""
                )
            case .main:
                MainTabView(
                    authRepository: authRepository,
                    familyRepository: familyRepository,
                    userRepository: userRepository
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

            // Deferred deep link: check clipboard for invite URL copied from the web landing page.
            // Shows "pasted from Safari" banner on iOS 16+ (non-blocking, expected UX).
            if appState.pendingInviteToken == nil,
               let clipboardString = UIPasteboard.general.string,
               let url = URL(string: clipboardString),
               let token = ParentodoApp.extractInviteToken(from: url) {
                appState.pendingInviteToken = token
            }

            let vm = LoginViewModel(
                authRepository: authRepository,
                userRepository: userRepository,
                geoRepository: geoRepository
            )
            loginViewModel = vm

            if let result = await vm.checkExistingSession() {
                guard !Task.isCancelled else { return }
                appState.currentUserUID = result.uid

                // Resolve pending invite if present
                await resolveInviteIfNeeded()

                let onboarded = await userRepository.checkOnboarded(uid: result.uid)
                guard !Task.isCancelled else { return }
                if onboarded {
                    if resolvedInvite != nil {
                        // Already-onboarded user always has a family → can't join another
                        resolvedInvite = nil
                        joinInviteError = "You are already in a family."
                    }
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
        .onChange(of: appState.pendingInviteToken) {
            Task { await resolveInviteIfNeeded() }
        }
        .alert("Invite", isPresented: Binding(
            get: { joinInviteError != nil },
            set: { if !$0 { joinInviteError = nil } }
        )) {
            Button("OK") { joinInviteError = nil }
        } message: {
            Text(joinInviteError ?? "")
        }
    }

    private func resolveInviteIfNeeded() async {
        guard let token = appState.pendingInviteToken else { return }
        appState.pendingInviteToken = nil
        do {
            if let invite = try await familyRepository.lookupInvite(token: token) {
                resolvedInvite = invite
            }
        } catch {
            CrashLogger.recordError(error, context: ["action": "resolveInvite"])
        }
    }
}
