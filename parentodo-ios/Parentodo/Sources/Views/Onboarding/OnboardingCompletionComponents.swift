import SwiftUI

// MARK: - Completion states

struct OnboardingSavingView: View {
    let isJoining: Bool
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(
                stage: .completion,
                onBack: onBack,
                isBackDisabled: true
            )

            Spacer(minLength: DSSpacing.gapXl)

            VStack(spacing: DSSpacing.gapXl) {
                ProgressView()
                    .controlSize(.large)
                    .tint(Color.onboardingPrimaryActionBackground)
                    .accessibilityLabel(
                        AppStrings.localized(
                            "onboarding.state.progress",
                            defaultValue: "Saving your family"
                        )
                    )

                VStack(spacing: DSSpacing.gapSm) {
                    Text(
                        AppStrings.localized(
                            "onboarding.state.joining_title",
                            defaultValue: "Setting up your family"
                        )
                    )
                    .font(.zenMaru(22, relativeTo: .title2))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                    Text(
                        isJoining
                            ? AppStrings.localized(
                                "onboarding.state.joining_message",
                                defaultValue: "Joining the invited family and saving your child information..."
                            )
                            : AppStrings.localized(
                                "onboarding.state.creating_message",
                                defaultValue: "Creating your family and adding the selected Guides..."
                            )
                    )
                    .font(.zenMaruRegular(15, relativeTo: .body))
                    .foregroundStyle(Color.onboardingSecondaryText)
                    .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: OnboardingLayout.contentMaxWidth)
            .padding(.horizontal, OnboardingLayout.screenMargin)

            Spacer()
        }
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .background(Color.onboardingSurface)
        .accessibilityElement(children: .contain)
    }
}

struct OnboardingCompletionView: View {
    let childCount: Int
    let guideCount: Int
    let joinedFamily: Bool
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(stage: .completion, onBack: {}, showsBackButton: false)

            ScrollView {
                VStack(spacing: DSSpacing.gapXl) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Color.onboardingPrimaryActionBackground)
                        .accessibilityHidden(true)

                    VStack(spacing: DSSpacing.gapSm) {
                        Text(
                            AppStrings.localized(
                                "onboarding.completion.title",
                                defaultValue: "Your family is ready"
                            )
                        )
                        .font(.zenMaru(24, relativeTo: .title2))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)

                        Text(
                            joinedFamily
                                ? AppStrings.localized(
                                    "onboarding.completion.joined_message",
                                    defaultValue: "You joined the family. Your child information is ready to use."
                                )
                                : AppStrings.localized(
                                    "onboarding.completion.created_message",
                                    defaultValue: "Your family is ready to use."
                                )
                        )
                        .font(.zenMaruRegular(15, relativeTo: .body))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .multilineTextAlignment(.center)

                        Text(
                            AppStrings.format(
                                "onboarding.completion.summary",
                                defaultValue: "%d child profiles · %d Guides",
                                childCount,
                                guideCount
                            )
                        )
                        .font(.zenMaruMedium(15, relativeTo: .body))
                        .foregroundStyle(Color.onboardingPrimaryActionBackground)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingLayout.screenMargin)
                .padding(.top, DSSpacing.gapXl)
            }

            OnboardingBottomBar(
                title: AppStrings.localized(
                    "onboarding.completion.action",
                    defaultValue: "Start using Parentodo"
                ),
                identifier: "onboarding-completion-continue",
                action: onContinue
            )
        }
        .background(Color.onboardingSurface)
    }
}
