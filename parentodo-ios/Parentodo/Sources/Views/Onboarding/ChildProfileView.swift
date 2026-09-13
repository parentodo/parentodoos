import SwiftUI

struct ChildProfileView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void

    @State var attemptedSubmit = false
    @State var isDatePickerPresented = false
    @State var datePickerValue = Date()
    @Environment(\.sizeCategory) var sizeCategory
    @FocusState var isNameFocused: Bool
    @AccessibilityFocusState var isErrorFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(stage: .children, onBack: moveBack)

            ScrollView {
                VStack(spacing: OnboardingLayout.sectionSpacing) {
                    VStack(spacing: DSSpacing.gapSm) {
                        Text(state.currentChildLabel)
                            .font(.zenMaru(22, relativeTo: .title2))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)

                        Text(state.currentChildProgressLabel)
                            .font(.zenMaruMedium(14, relativeTo: .callout))
                            .foregroundStyle(Color.onboardingSecondaryText)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)

                    ZStack {
                        Circle()
                            .fill(Color.onboardingSurfaceElevated)
                            .frame(
                                width: OnboardingLayout.profileAvatarContainerSize,
                                height: OnboardingLayout.profileAvatarContainerSize
                            )

                        AvatarImageView(
                            style: draft.gender.familyAvatarStyle,
                            size: OnboardingLayout.avatarSize
                        )
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: DSSpacing.gapLg) {
                        ProfileInputRow(
                            placeholder: AppStrings.localized(
                                "onboarding.child_profile.name.placeholder",
                                defaultValue: "Enter a name or nickname"
                            ),
                            text: nameBinding,
                            label: AppStrings.localized(
                                "onboarding.child_profile.name.label",
                                defaultValue: "Name or nickname"
                            ),
                            errorMessage: nameError,
                            focus: $isNameFocused,
                            identifier: "onboarding-child-name",
                            onSubmit: prepareDatePicker
                        )

                        statusSelector
                        dateSelector
                        genderSelector

                        if let validationError {
                            OnboardingInlineError(
                                message: AppStrings.localized(
                                    "onboarding.child_profile.error.summary",
                                    defaultValue: "Review the highlighted field."
                                ),
                                identifier: "onboarding-child-profile-error",
                                accessibilityMessage: validationError.message
                            )
                            .accessibilityFocused($isErrorFocused)
                        }
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingLayout.screenMargin)
                .padding(.top, DSSpacing.gapLg)
                .padding(.bottom, DSSpacing.gapXl)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.onboardingSurface)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingBottomBar(
                title: AppStrings.localized(
                    "onboarding.child_profile.action.next",
                    defaultValue: "Continue"
                ),
                identifier: "dual-next",
                action: handleNext
            )
        }
        .onAppear {
            state.prepareChildDrafts()
            if draft.name.isEmpty {
                isNameFocused = true
            }
        }
        .onChange(of: validationError) { _, newValue in
            if newValue != nil {
                isErrorFocused = true
            }
        }
        .sheet(isPresented: $isDatePickerPresented) {
            datePickerSheet
        }
    }
}
