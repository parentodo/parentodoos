import SwiftUI
import UIKit
import AuthenticationServices

struct LoginSheet: View {
    @Bindable var viewModel: LoginViewModel
    @Binding var emailText: String
    @Binding var passwordText: String
    let onAppleSignIn: () -> Void
    let onGoogleSignIn: () -> Void
    let onSendLink: () -> Void

    @ScaledMetric(relativeTo: .headline) private var providerIconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .headline) private var providerLabelSize: CGFloat = 19
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        sheetContent
            .background {
                sheetSurface
            }
            .onChange(of: viewModel.errorMessage) { _, message in
                guard let message, !message.isEmpty else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
            }
    }

    @ViewBuilder
    private var sheetContent: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView {
                content
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            content
        }
    }

    private var sheetSurface: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: DSRadius.surface,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: DSRadius.surface,
            style: .continuous
        )
        .fill(DSColor.fillCream)
        .ignoresSafeArea(edges: [.bottom, .horizontal])
        .shadow(color: .black.opacity(0.06), radius: 16, y: -6)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            providerButtons

            divider
                .padding(.vertical, DSSpacing.space12)

            emailSection

            if let error = viewModel.errorMessage {
                Text(error)
                    .dsText(.bodySmall, ink: .accent)
                    .padding(.top, DSSpacing.space12)
            }

            if viewModel.isLoading {
                ProgressView()
                    .tint(DSColor.fillPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, DSSpacing.space12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DSSpacing.space24)
        .padding(.top, DSSpacing.space20)
        .padding(.bottom, DSSpacing.space20)
    }

    private var providerButtons: some View {
        VStack(spacing: DSSpacing.space12) {
            AppleSignInButton(action: onAppleSignIn)
                .frame(height: DSControlHeight.field)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.thumbL))
                .disabled(viewModel.isLoading)

            Button(action: onGoogleSignIn) {
                HStack(spacing: DSSpacing.space8) {
                    Image("google_logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: providerIconSize, height: providerIconSize)
                        .accessibilityHidden(true)
                    Text(AppStrings.auth("auth.google.sign_in", defaultValue: "Sign in with Google"))
                        .font(.system(size: providerLabelSize, weight: .medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(DSColor.inkHeading)
                .padding(.horizontal, DSSpacing.componentPaddingXMd)
                .padding(.vertical, DSSpacing.componentPaddingYMd)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DSControlHeight.field)
                .background(DSColor.surfacePage, in: RoundedRectangle(cornerRadius: DSRadius.thumbL))
                .overlay {
                    // A button has no placeholder to mark its edge (D-34), so its outline keeps 3:1 on cream.
                    RoundedRectangle(cornerRadius: DSRadius.thumbL)
                        .strokeBorder(DSColor.inkSecondary, lineWidth: DSLineWidth.divider)
                        .allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading)
            .accessibilityIdentifier("login-google-sign-in")
        }
    }

    private var divider: some View {
        HStack(spacing: DSSpacing.space12) {
            Rectangle()
                .fill(DSColor.strokeDivider)
                .frame(height: DSLineWidth.divider)
            Text(AppStrings.auth("auth.divider.or", defaultValue: "or"))
                .dsText(.bodySmall, ink: .secondary)
            Rectangle()
                .fill(DSColor.strokeDivider)
                .frame(height: DSLineWidth.divider)
        }
    }

    private var emailSection: some View {
        Group {
            if viewModel.emailFlowState == .idle
                || viewModel.emailFlowState == .sending {
                EmailIdleView(
                    emailText: $emailText,
                    isLoading: viewModel.isLoading,
                    onSend: onSendLink
                )
            } else {
                EmailWaitingView(
                    viewModel: viewModel,
                    passwordText: $passwordText
                ) {
                    viewModel.resetToIdle()
                    emailText = ""
                }
            }
        }
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.3),
            value: viewModel.emailFlowState
        )
    }
}

// MARK: - Apple Sign-In Button (visual wrapper)

/// UIViewRepresentable wrapper for ASAuthorizationAppleIDButton.
/// Provides Apple's standard button appearance while decoupling the
/// authorization flow from SwiftUI's view lifecycle.
struct AppleSignInButton: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(
            type: .signIn, style: .black
        )
        button.cornerRadius = DSRadius.thumbL
        button.addTarget(
            context.coordinator,
            action: #selector(Coordinator.tapped),
            for: .touchUpInside
        )
        return button
    }

    func updateUIView(
        _ uiView: ASAuthorizationAppleIDButton, context: Context
    ) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    final class Coordinator {
        let action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}
