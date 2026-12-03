import SwiftUI

struct ChildProfileView: View {
    @Bindable var state: OnboardingState
    var onBack: () -> Void
    var onComplete: () -> Void

    @State var attemptedSubmit = false
    @State var isDatePickerPresented = false
    @State var datePickerValue = Date()
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.calendar) var calendar
    @Environment(\.appClock) var clock
    @FocusState var isNameFocused: Bool
    @AccessibilityFocusState var isErrorFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: DSSpacing.space24) {
                Text(state.currentChildLabel)
                    .dsText(.titleSection, ink: .heading)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: DSSpacing.space12) {
                    DSAvatar(size: .profile) {
                        AvatarImageView(
                            style: draft.gender.familyAvatarStyle,
                            size: DSAvatarSize.profile.pictureDiameter
                        )
                    }

                    ProfileInputRow(
                        placeholder: AppStrings.onboarding(
                            "onboarding.child_profile.name.placeholder",
                            defaultValue: "Enter a name or nickname"
                        ),
                        text: nameBinding,
                        label: AppStrings.onboarding(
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
                            message: AppStrings.onboarding(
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
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space16)
            .padding(.bottom, DSSpacing.space24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DSColor.surfacePage)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DualBottomButtons(
                backTitle: AppStrings.common("app.action.back", defaultValue: "Back"),
                nextTitle: AppStrings.onboarding("onboarding.child_profile.action.next", defaultValue: "Continue"),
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
