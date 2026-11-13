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
            topLeadingRadius: DSRadius.surfaceXl,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: DSRadius.surfaceXl,
            style: .continuous
        )
        .fill(Color.onboardingCream)
        .ignoresSafeArea(edges: [.bottom, .horizontal])
        .shadow(color: .black.opacity(0.06), radius: 16, y: -6)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            providerButtons

            divider
                .padding(.vertical, DSSpacing.gapMd)

            emailSection

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.zenMaruRegular(14, relativeTo: .footnote))
                    .foregroundStyle(Color.onboardingError)
                    .padding(.top, DSSpacing.gapMd)
            }

            if viewModel.isLoading {
                ProgressView()
                    .tint(Color.onboardingPrimaryActionBackground)
                    .frame(maxWidth: .infinity)
                    .padding(.top, DSSpacing.gapMd)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .padding(.top, 20)
        .padding(.bottom, 20)
    }

    private var providerButtons: some View {
        VStack(spacing: DSSpacing.gapMd) {
            AppleSignInButton(action: onAppleSignIn)
                .frame(height: DSControlHeight.field)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlMd))
                .disabled(viewModel.isLoading)

            Button(action: onGoogleSignIn) {
                HStack(spacing: DSSpacing.gapSm) {
                    Image("google_logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: providerIconSize, height: providerIconSize)
                    Text(AppStrings.auth("auth.google.sign_in", defaultValue: "Sign in with Google"))
                        .font(.system(size: providerLabelSize, weight: .medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.onboardingHeadingText)
                .padding(.horizontal, DSSpacing.componentPaddingXMd)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DSControlHeight.field)
                .background(Color.white, in: RoundedRectangle(cornerRadius: DSRadius.controlMd))
                .overlay {
                    RoundedRectangle(cornerRadius: DSRadius.controlMd)
                        .strokeBorder(Color.onboardingControlBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading)
            .accessibilityIdentifier("login-google-sign-in")
        }
    }

    private var divider: some View {
        HStack(spacing: DSSpacing.gapMd) {
            Rectangle()
                .fill(Color.onboardingBorder)
                .frame(height: 1)
            Text(AppStrings.auth("auth.divider.or", defaultValue: "or"))
                .font(.zenMaruRegular(13, relativeTo: .footnote))
                .foregroundStyle(Color.onboardingMutedInk)
            Rectangle()
                .fill(Color.onboardingBorder)
                .frame(height: 1)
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
        button.cornerRadius = DSRadius.controlMd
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
