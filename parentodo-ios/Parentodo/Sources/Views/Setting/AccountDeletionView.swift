import AuthenticationServices
import SwiftUI
import UIKit

/// Settings > Account > Delete Account. One screen, one destructive button, no typing challenge.
struct AccountDeletionView: View {
    let viewModel: AccountDeletionViewModel
    let authRepository: AuthRepositoryProtocol
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var appleCoordinator = AppleSignInCoordinator()

    private var prediction: AccountDeletionViewModel.Prediction {
        .make(familyId: store.familyId, members: store.members, currentUserUID: appState.currentUserUID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.space16) {
                ForEach(viewModel.points(for: prediction), id: \.self) { point in
                    Text(point)
                        .dsText(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                statusSection
                reauthenticationSection
                actionSection
            }
            .padding(DSSpacing.space24)
            .disabled(viewModel.isWorking)
        }
        .background(DSColor.surfacePage)
        .navigationTitle(AppStrings.settings("settings.delete_account.title", defaultValue: "Delete Account"))
        .task(id: appState.accountDeletionReauthLink) { await consumeReauthLink() }
    }

    @ViewBuilder
    private var statusSection: some View {
        if viewModel.isWorking {
            ProgressView(AppStrings.settings(
                "settings.account_deletion.working", defaultValue: "Deleting your account…"
            ))
            .accessibilityIdentifier("account-deletion-progress")
        }
        if let error = viewModel.errorMessage {
            Text(error)
                .dsText(.bodySmall, ink: .accent)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("account-deletion-error")
        }
        if viewModel.reauthenticationConfirmed {
            Text(AppStrings.settings(
                "settings.account_deletion.reauth.link.confirmed",
                defaultValue: "You're signed in again. Tap Delete My Account to finish."
            ))
            .dsText(.bodySmall, ink: .secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actionSection: some View {
        if viewModel.phase == .confirming || viewModel.isWorking {
            DSButton(
                AppStrings.settings("settings.account_deletion.confirm", defaultValue: "Delete My Account"),
                variant: .greyAccent, width: .fill, accessibilityIdentifier: "account-deletion-confirm"
            ) {
                Task { await viewModel.confirmDeletion(prediction: prediction) }
            }
        }
        DSButton(
            AppStrings.settings("settings.account_deletion.cancel", defaultValue: "Cancel"),
            variant: .greyQuiet, width: .fill, accessibilityIdentifier: "account-deletion-cancel"
        ) {
            dismiss()
        }
    }

    @ViewBuilder
    private var reauthenticationSection: some View {
        if case .needsReauthentication(let provider) = viewModel.phase {
            Text(AppStrings.settings(
                "settings.account_deletion.reauth.title", defaultValue: "Sign in again to continue"
            ))
            .dsText(.titleSection)
            Text(AppStrings.settings(
                "settings.account_deletion.reauth.message",
                defaultValue: "For your security, confirm it's you before your account is deleted."
            ))
            .dsText(.bodySmall, ink: .secondary)
            .fixedSize(horizontal: false, vertical: true)
            reauthenticationControls(for: provider)
        }
    }

    @ViewBuilder
    private func reauthenticationControls(for provider: AccountSignInProvider) -> some View {
        switch provider {
        case .apple:
            DSButton(
                AppStrings.settings("settings.account_deletion.reauth.apple", defaultValue: "Continue with Apple"),
                width: .fill, accessibilityIdentifier: "account-deletion-reauth-apple"
            ) {
                Task { await reauthenticateWithApple() }
            }
        case .google:
            DSButton(
                AppStrings.settings("settings.account_deletion.reauth.google", defaultValue: "Continue with Google"),
                width: .fill, accessibilityIdentifier: "account-deletion-reauth-google"
            ) {
                reauthenticateWithGoogle()
            }
        case .emailPassword:
            AccountDeletionPasswordControls(viewModel: viewModel, password: $password, prediction: prediction)
        case .other:
            Text(AppStrings.settings(
                "settings.account_deletion.reauth.unavailable",
                defaultValue: "Log out, sign in again, and then delete your account within 5 minutes."
            ))
            .dsText(.body)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func consumeReauthLink() async {
        guard let link = appState.accountDeletionReauthLink else { return }
        appState.accountDeletionReauthLink = nil
        await viewModel.completeLinkReauthentication(url: link)
    }

    private func reauthenticateWithGoogle() {
        let presenter = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.rootViewController
        guard let presenter else { return }
        Task { await viewModel.reauthenticateWithGoogle(presenting: presenter, prediction: prediction) }
    }

    private func reauthenticateWithApple() async {
        let hashedNonce = authRepository.generateNonce()
        guard let rawNonce = authRepository.currentRawNonce() else { return }
        authRepository.clearNonce()
        do {
            let authorization = try await appleCoordinator.signIn(hashedNonce: hashedNonce)
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let idToken = credential.identityToken else {
                viewModel.reauthenticationDidNotComplete()
                return
            }
            await viewModel.reauthenticateWithApple(
                idToken: idToken,
                nonce: rawNonce,
                authorizationCode: credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) },
                prediction: prediction
            )
        } catch let error as ASAuthorizationError where error.code == .canceled {
            CrashLogger.log("Account deletion: Apple re-login canceled")
        } catch {
            viewModel.reauthenticationDidNotComplete()
        }
    }
}

private struct AccountDeletionPasswordControls: View {
    let viewModel: AccountDeletionViewModel
    @Binding var password: String
    let prediction: AccountDeletionViewModel.Prediction

    private var placeholder: String {
        AppStrings.settings("settings.account_deletion.reauth.password.placeholder", defaultValue: "Password")
    }

    var body: some View {
        SecureField("", text: $password, prompt: Text(placeholder))
            .textContentType(.password)
            .dsText(.body, ink: .input)
            .padding(.horizontal, DSSpacing.space16)
            .frame(maxWidth: .infinity, minHeight: DSControlHeight.row)
            .dsSurface(.field(.idle))
            .accessibilityLabel(placeholder)
            .accessibilityIdentifier("account-deletion-password")
        DSButton(
            AppStrings.settings(
                "settings.account_deletion.reauth.password.continue", defaultValue: "Confirm Password"
            ),
            width: .fill, accessibilityIdentifier: "account-deletion-password-continue"
        ) {
            Task { await viewModel.reauthenticate(password: password, prediction: prediction) }
        }
        .disabled(password.isEmpty)
        DSButton(
            AppStrings.settings(
                "settings.account_deletion.reauth.link.send", defaultValue: "Email me a sign-in link"
            ),
            variant: .pinkText, width: .fill, accessibilityIdentifier: "account-deletion-send-link"
        ) {
            Task { await viewModel.sendReauthenticationLink() }
        }
        if viewModel.reauthenticationLinkSent {
            Text(AppStrings.settings(
                "settings.account_deletion.reauth.link.sent",
                defaultValue: "We sent a link to your email. Open it on this device to continue."
            ))
            .dsText(.bodySmall, ink: .secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
