import SwiftUI
import AppTrackingTransparency

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var familyDataStore

    let authRepository: AuthRepositoryProtocol
    let userRepository: UserRepositoryProtocol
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
                    familyDataStore: familyDataStore,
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
            // Retry invite resolution after login — the token may have been
            // received before authentication, so Firestore lookup failed.
            if new == .onboarding {
                Task { await resolveInviteIfNeeded() }
            }
        }
        .task {
            guard !hasCheckedSession else { return }
            hasCheckedSession = true

            await checkClipboardForInvite()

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

    private static let clipboardCheckedKey = "hasCheckedClipboardInvite"

    private func checkClipboardForInvite() async {
        guard !UserDefaults.standard.bool(forKey: Self.clipboardCheckedKey),
              resolvedInvite == nil,
              UIPasteboard.general.hasStrings,
              let clipboardString = UIPasteboard.general.string,
              let url = URL(string: clipboardString),
              let token = ParentodoApp.extractInviteToken(from: url) else {
            UserDefaults.standard.set(true, forKey: Self.clipboardCheckedKey)
            return
        }
        UserDefaults.standard.set(true, forKey: Self.clipboardCheckedKey)
        CrashLogger.log("Invite: clipboard detected token=\(token)")
        await resolveInviteToken(token)
    }

    private func resolveInviteIfNeeded() async {
        guard let token = appState.pendingInviteToken else { return }
        await resolveInviteToken(token)
    }

    private func resolveInviteToken(_ token: String) async {
        guard resolvedInvite == nil else { return }
        CrashLogger.debugLog("[Invite] resolving token=\(token)")
        do {
            if let invite = try await familyRepository.lookupInvite(token: token) {
                CrashLogger.debugLog("[Invite] resolved familyId=\(invite.familyId)")
                resolvedInvite = invite
                appState.pendingInviteToken = nil
            } else {
                CrashLogger.debugLog("[Invite] not found for token=\(token)")
                appState.pendingInviteToken = nil
            }
        } catch {
            // Keep pendingInviteToken so it can be retried after authentication
            CrashLogger.debugLog("[Invite] lookup failed (will retry): \(error.localizedDescription)")
            CrashLogger.recordError(error, context: ["action": "resolveInvite"])
        }
    }
}
