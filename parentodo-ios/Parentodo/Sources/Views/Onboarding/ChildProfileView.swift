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
        ScrollView {
            VStack(spacing: DSSpacing.gapLg) {
                Text(state.currentChildLabel)
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(Color.onboardingHeadingText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                AvatarImageView(
                    style: draft.gender.familyAvatarStyle,
                    size: OnboardingLayout.avatarSize
                )
                .clipShape(Circle())
                .accessibilityHidden(true)

                VStack(spacing: OnboardingLayout.rowGap) {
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
            .padding(.top, OnboardingLayout.pageTitleTopInset)
            .padding(.bottom, DSSpacing.gapXl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.onboardingSurface)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DualBottomButtons(
                backTitle: AppStrings.localized("app.action.back", defaultValue: "Back"),
                nextTitle: AppStrings.localized(
                    "onboarding.child_profile.action.next",
                    defaultValue: "Continue"
                ),
                nextIdentifier: "dual-next",
                onBack: moveBack,
                onNext: handleNext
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
