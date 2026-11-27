import SwiftUI
import AppTrackingTransparency

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var familyDataStore
    @Environment(RescheduleCoordinator.self) private var rescheduleCoordinator

    let authRepository: AuthRepositoryProtocol
    let userRepository: UserRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let loginViewModel: LoginViewModel
    let session: SessionSigningOut
    @State private var hasCheckedSession = false
    @State private var resolvedInvite: Invite?
    @State private var joinInviteError: String?
    @State private var inviteNotice: String?
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.analytics) private var analytics
    @Environment(\.self) private var environment

    var body: some View {
        Group {
            switch appState.currentFlow {
            case .splash:
                SplashView()
                    .analyticsScreen(.splash)
            case .start:
                StartView()
                    .analyticsScreen(.start)
            case .login:
                LoginView(viewModel: loginViewModel, authRepository: authRepository)
                    .analyticsScreen(.login)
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
                    .analyticsScreen(.tutorial)
            case .att:
                ATTPromptView(
                    userRepository: userRepository,
                    uid: appState.currentUserUID ?? ""
                )
                .analyticsScreen(.att)
            case .main:
                MainTabView(
                    authRepository: authRepository,
                    session: session,
                    familyRepository: familyRepository,
                    userRepository: userRepository
                )
            }
        }
        .animation(
            accessibilityReduceMotion ? nil : .easeInOut(duration: 0.3),
            value: appState.currentFlow
        )
        .onChange(of: appState.currentFlow) { old, new in
            // Only reset on logout (from .main to .login). The sign-out already replaced the login view model.
            if old == .main && new == .login {
                resolvedInvite = nil
                hasCheckedSession = true
            }
            // Leaving onboarding cancels a Universal Link invite path. Without
            // this cleanup, returning to onboarding later would silently reuse
            // the old invite instead of allowing a fresh-family path.
            if old == .onboarding && new == .start {
                resolvedInvite = nil
                joinInviteError = nil
            }
            // Retry invite resolution after login — the token may have been
            // received before authentication, so Firestore lookup failed.
            if new == .onboarding {
                Task { await resolveInviteIfNeeded() }
            }
        }
        .onChange(of: familyDataStore.familyId, initial: true) { _, familyId in
            analytics.setFamily(familyId)
        }
        .task {
            FeltPrewarm.start(displayScale: environment.displayScale, in: environment)
            guard !hasCheckedSession else { return }
            hasCheckedSession = true

            if let result = await loginViewModel.checkExistingSession() {
                rescheduleCoordinator.launchSessionChecked(.validSession)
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
                        joinInviteError = AppStrings.onboarding(
                            "onboarding.error.already_in_family",
                            defaultValue: "You are already in a family."
                        )
                    }
                    if ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
                        appState.currentFlow = .att
                    } else {
                        appState.currentFlow = .main
                    }
                } else {
                    appState.currentFlow = .onboarding
                }
            } else {
                // Owner Q2/Q10: the explicit "no valid session" result, not the start screen, clears the queue.
                rescheduleCoordinator.launchSessionChecked(.noValidSession)
            }
        }
        .onChange(of: appState.pendingInviteToken) {
            Task { await resolveInviteIfNeeded() }
        }
        .onChange(of: appState.pendingMagicLinkURL) { _, url in
            guard let url, appState.currentFlow == .main else { return }
            appState.pendingMagicLinkURL = nil
            if PreferenceStore.accountDeletionReauthPending() {
                appState.accountDeletionReauthLink = url
                return
            }
            inviteNotice = AppStrings.common(
                "app.magic_link.already_signed_in",
                defaultValue: "You are already signed in on this device."
            )
        }
        .dsModal(presentedInviteErrorModal)
        .dsModal(presentedInviteNoticeModal)
        .dsModal(presentedAccountDeletionNoticeModal)
        .dsModal(presentedSignInNoticeModal)
    }

    private var presentedSignInNoticeModal: DSModal<EmptyView>? {
        appState.signInNotice.map { message in
            Self.modal(
                title: AppStrings.auth("auth.sign_in.notice.title", defaultValue: "Couldn't sign in"),
                message: message,
                identifier: "root-sign-in-notice-ok"
            ) { appState.signInNotice = nil }
        }
    }

    private var presentedAccountDeletionNoticeModal: DSModal<EmptyView>? {
        appState.accountDeletionNotice.map { notice in
            Self.accountDeletionNoticeModal(message: notice.message) { appState.accountDeletionNotice = nil }
        }
    }

    private var presentedInviteErrorModal: DSModal<EmptyView>? {
        joinInviteError.map { message in
            Self.inviteErrorModal(message: message) { joinInviteError = nil }
        }
    }

    private var presentedInviteNoticeModal: DSModal<EmptyView>? {
        inviteNotice.map { message in
            Self.inviteNoticeModal(message: message) { inviteNotice = nil }
        }
    }

    private func resolveInviteIfNeeded() async {
        guard let token = appState.pendingInviteToken else { return }
        await resolveInviteToken(token)
    }

    private func resolveInviteToken(_ token: String) async {
        guard resolvedInvite == nil else { return }
        CrashLogger.debugLog("[Invite] resolving token=\(token)")
        do {
            let invite = try await familyRepository.lookupInvite(token: token)
            guard appState.pendingInviteToken == token else { return }
            if let invite {
                CrashLogger.debugLog("[Invite] resolved familyId=\(invite.familyId)")
                if appState.currentFlow == .main {
                    inviteNotice = AppStrings.common(
                        "app.invite.already_in_family",
                        defaultValue: "You are already in a family. Leave it in Settings before joining another."
                    )
                } else {
                    resolvedInvite = invite
                }
                appState.pendingInviteToken = nil
            } else {
                CrashLogger.debugLog("[Invite] not found for token=\(token)")
                appState.pendingInviteToken = nil
                inviteNotice = AppStrings.common(
                    "app.invite.invalid",
                    defaultValue: "This invite link is invalid or has expired."
                )
            }
        } catch {
            // Keep pendingInviteToken so it can be retried after authentication
            CrashLogger.debugLog("[Invite] lookup failed (will retry): \(error.localizedDescription)")
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "resolveInvite"]))
        }
    }
}

extension RootView {
    static func inviteErrorModal(message: String, dismiss: @escaping @MainActor () -> Void) -> DSModal<EmptyView> {
        modal(
            title: AppStrings.onboarding("onboarding.invite.alert.title", defaultValue: "Invite"),
            message: message,
            identifier: "root-invite-error-ok",
            dismiss: dismiss
        )
    }

    static func inviteNoticeModal(message: String, dismiss: @escaping @MainActor () -> Void) -> DSModal<EmptyView> {
        modal(
            title: AppStrings.common("app.invite.notice.title", defaultValue: "Invite"),
            message: message,
            identifier: "root-invite-notice-ok",
            dismiss: dismiss
        )
    }

    static func accountDeletionNoticeModal(
        message: String,
        dismiss: @escaping @MainActor () -> Void
    ) -> DSModal<EmptyView> {
        modal(
            title: AppStrings.settings("settings.account_deletion.notice.title", defaultValue: "Account deletion"),
            message: message,
            identifier: "root-account-deletion-notice-ok",
            dismiss: dismiss
        )
    }

    private static func modal(
        title: String,
        message: String,
        identifier: String,
        dismiss: @escaping @MainActor () -> Void
    ) -> DSModal<EmptyView> {
        DSModal(
            title: title,
            message: message,
            actions: [
                DSRoleAction(
                    .primary,
                    DSAction(
                        AppStrings.common("app.action.ok", defaultValue: "OK"),
                        accessibilityIdentifier: identifier,
                        perform: dismiss
                    )
                )
            ]
        )
    }
}
