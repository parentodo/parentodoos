import SwiftUI

struct InvitePromptView: View {
    var onYes: () -> Void
    var onNo: () -> Void
    var onBack: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(stage: .family, onBack: onBack)

            ScrollView {
                VStack(spacing: DSSpacing.space24) {
                    Image(systemName: "envelope.open.fill")
                        .symbolFont(56)
                        .foregroundStyle(DSColor.fillPrimary)
                        .accessibilityHidden(true)

                    VStack(spacing: DSSpacing.space8) {
                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.title",
                                defaultValue: "How would you like to start?"
                            )
                        )
                        .font(.zenMaru(DSFont.titleDetail, relativeTo: .title2))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.subtitle",
                                defaultValue: "Join a family with an invite code, or create a new family " +
                                    "for your household."
                            )
                        )
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .foregroundStyle(DSColor.inkSecondary)
                        .multilineTextAlignment(.center)

                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.sharing_note",
                                defaultValue: "Family members can share the same Todos and child profiles."
                            )
                        )
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .callout))
                        .foregroundStyle(DSColor.inkSecondary)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, DSSpacing.space24)
                .padding(.top, DSSpacing.space24)
                .padding(.bottom, DSSpacing.space24)
            }

            VStack(spacing: DSSpacing.space8) {
                OnboardingPrimaryActionButton(
                    title: AppStrings.onboarding(
                        "onboarding.invite.action.join",
                        defaultValue: "Join with an invite code"
                    ),
                    identifier: "invite-yes-code",
                    action: onYes
                )
                OnboardingSecondaryActionButton(
                    title: AppStrings.onboarding("onboarding.invite.action.create", defaultValue: "Start a new family"),
                    identifier: "invite-no-start-fresh",
                    systemImage: "plus.circle",
                    action: onNo
                )
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space8)
            .padding(.bottom, DSSpacing.space24)
            .background(DSColor.surfacePage)
        }
        .background(DSColor.surfacePage)
        .navigationBarBackButtonHidden()
    }
}
