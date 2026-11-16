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
                        .foregroundStyle(DSColor.iconPrimary)
                        .accessibilityHidden(true)

                    VStack(spacing: DSSpacing.space8) {
                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.title",
                                defaultValue: "How would you like to start?"
                            )
                        )
                        .dsText(.titleSection)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.subtitle",
                                defaultValue: "Join a family with an invite code, or create a new family " +
                                    "for your household."
                            )
                        )
                        .dsText(.body, ink: .secondary)
                        .multilineTextAlignment(.center)

                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.sharing_note",
                                defaultValue: "Family members can share the same Todos and child profiles."
                            )
                        )
                        .dsText(.bodySmall, ink: .secondary)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, DSSpacing.space24)
                .padding(.top, DSSpacing.space24)
                .padding(.bottom, DSSpacing.space24)
            }

            VStack(spacing: DSSpacing.space20) {
                DSButton(
                    AppStrings.onboarding(
                        "onboarding.invite.action.join",
                        defaultValue: "Join with an invite code"
                    ),
                    variant: .pink,
                    width: .fill,
                    accessibilityIdentifier: "invite-yes-code",
                    action: onYes
                )
                DSButton(
                    AppStrings.onboarding("onboarding.invite.action.create", defaultValue: "Start a new family"),
                    icon: Image(systemName: "plus.circle"),
                    variant: .pinkOutline,
                    width: .fill,
                    accessibilityIdentifier: "invite-no-start-fresh",
                    action: onNo
                )
            }
            .frame(maxWidth: DSComponentWidth.pageContent)
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space20)
            .padding(.bottom, DSSpacing.space24)
            .frame(maxWidth: .infinity)
            .background(DSColor.surfacePage)
        }
        .background(DSColor.surfacePage)
        .navigationBarBackButtonHidden()
    }
}
