import SwiftUI

struct InvitePromptView: View {
    var onYes: () -> Void
    var onNo: () -> Void
    var onBack: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(stage: .family, onBack: onBack)

            ScrollView {
                VStack(spacing: OnboardingLayout.sectionSpacing) {
                    Image(systemName: "envelope.open.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Color.onboardingPrimaryActionBackground)
                        .accessibilityHidden(true)

                    VStack(spacing: DSSpacing.gapSm) {
                        Text(
                            AppStrings.localized(
                                "onboarding.invite.title",
                                defaultValue: "How would you like to start?"
                            )
                        )
                        .font(.zenMaru(24, relativeTo: .title2))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.localized(
                                "onboarding.invite.subtitle",
                                defaultValue: "Join a family with an invite code, or create a new family " +
                                    "for your household."
                            )
                        )
                        .font(.zenMaruRegular(15, relativeTo: .body))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .multilineTextAlignment(.center)

                        Text(
                            AppStrings.localized(
                                "onboarding.invite.sharing_note",
                                defaultValue: "Family members can share the same Todos and child profiles."
                            )
                        )
                        .font(.zenMaruRegular(14, relativeTo: .callout))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingLayout.screenMargin)
                .padding(.top, OnboardingLayout.sectionSpacing)
                .padding(.bottom, DSSpacing.gapXl)
            }

            VStack(spacing: DSSpacing.gapSm) {
                OnboardingPrimaryActionButton(
                    title: AppStrings.localized(
                        "onboarding.invite.action.join",
                        defaultValue: "Join with an invite code"
                    ),
                    identifier: "invite-yes-code",
                    action: onYes
                )
                OnboardingSecondaryActionButton(
                    title: AppStrings.localized(
                        "onboarding.invite.action.create",
                        defaultValue: "Start a new family"
                    ),
                    identifier: "invite-no-start-fresh",
                    systemImage: "plus.circle",
                    action: onNo
                )
            }
            .padding(.horizontal, OnboardingLayout.screenMargin)
            .padding(.top, DSSpacing.componentPaddingYSm)
            .padding(.bottom, DSSpacing.componentPaddingXLg)
            .background(Color.onboardingSurface)
        }
        .background(Color.onboardingSurface)
        .navigationBarBackButtonHidden()
    }
}
