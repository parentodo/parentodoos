import SwiftUI

struct InviteCodeEntryView: View {
    let familyRepository: FamilyRepositoryProtocol
    var onResolved: (Invite) -> Void
    var onBack: () -> Void

    @State private var viewModel: InviteCodeEntryViewModel
    @FocusState private var isFieldFocused: Bool
    @AccessibilityFocusState private var isErrorFocused: Bool

    init(
        familyRepository: FamilyRepositoryProtocol,
        onResolved: @escaping (Invite) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.familyRepository = familyRepository
        self.onResolved = onResolved
        self.onBack = onBack
        _viewModel = State(
            initialValue: InviteCodeEntryViewModel(
                familyRepository: familyRepository
            )
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(
                stage: .family,
                onBack: {
                    viewModel.cancelSubmission()
                    onBack()
                }
            )

            ScrollView {
                VStack(spacing: OnboardingLayout.sectionSpacing) {
                    VStack(spacing: DSSpacing.gapSm) {
                        Text(
                            AppStrings.localized(
                                "onboarding.invite.code.title",
                                defaultValue: "Enter your invite code"
                            )
                        )
                        .font(.zenMaru(22, relativeTo: .title2))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.localized(
                                "onboarding.invite.code.subtitle",
                                defaultValue: "Enter the 6-digit code shared by your family member."
                            )
                        )
                        .font(.zenMaruRegular(15, relativeTo: .body))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)

                    codeInputArea

                    if let errorMessage = viewModel.errorMessage {
                        OnboardingInlineError(
                            message: errorMessage,
                            identifier: "onboarding-invite-code-error"
                        )
                        .accessibilityFocused($isErrorFocused)
                    }

                    if viewModel.isLoading {
                        Text(
                            AppStrings.localized(
                                "onboarding.invite.code.loading",
                                defaultValue: "Checking the invite..."
                            )
                        )
                        .font(.zenMaruRegular(14, relativeTo: .callout))
                        .foregroundStyle(Color.onboardingSecondaryText)
                    }
                }
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingLayout.screenMargin)
                .padding(.top, OnboardingLayout.sectionSpacing)
                .padding(.bottom, DSSpacing.gapXl)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.onboardingSurface)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingBottomBar(
                title: AppStrings.localized(
                    "onboarding.invite.code.action",
                    defaultValue: "Join family"
                ),
                loadingTitle: AppStrings.localized(
                    "onboarding.invite.code.joining",
                    defaultValue: "Joining family..."
                ),
                identifier: "onboarding-invite-code-submit",
                isDisabled: !viewModel.isReadyToSubmit,
                isLoading: viewModel.isLoading,
                disabledReason: AppStrings.localized(
                    "onboarding.invite.code.disabled",
                    defaultValue: "Enter all 6 digits to continue."
                ),
                action: submitCode
            )
        }
        .onAppear { isFieldFocused = true }
        .onChange(of: viewModel.errorMessage) { _, newValue in
            if newValue != nil {
                isErrorFocused = true
            }
        }
    }

    // MARK: - Code Input Area

    private var codeInputArea: some View {
        ZStack {
            HStack(spacing: OnboardingLayout.codeSlotSpacing) {
                ForEach(0..<6, id: \.self) { index in
                    digitSlot(at: index)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .allowsHitTesting(false)

            TextField("", text: codeBinding)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .submitLabel(.go)
                .focused($isFieldFocused)
                .textFieldStyle(.plain)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity)
                .frame(minHeight: OnboardingLayout.controlMinHeight)
                .contentShape(Rectangle())
                .accessibilityLabel(
                    AppStrings.localized(
                        "onboarding.invite.code.accessibility",
                        defaultValue: "6-digit invite code"
                    )
                )
                .accessibilityValue(codeAccessibilityValue)
                .accessibilityHint(
                    AppStrings.localized(
                        "onboarding.invite.code.accessibility_hint",
                        defaultValue: "Enter the code, then activate Join family."
                    )
                )
                .accessibilityIdentifier("onboarding-invite-code")
                .disabled(viewModel.isLoading)
                .onChange(of: viewModel.code) { _, newValue in
                    _ = viewModel.filterInput(newValue)
                }
                .onSubmit(submitCode)
        }
        .padding(.horizontal, DSSpacing.componentPaddingYSm)
    }

    private var codeBinding: Binding<String> {
        Binding(
            get: { viewModel.code },
            set: { viewModel.code = $0 }
        )
    }

    private var codeCharacters: [Character] {
        Array(viewModel.code)
    }

    private var codeAccessibilityValue: String {
        guard !codeCharacters.isEmpty else {
            return AppStrings.localized(
                "onboarding.invite.code.empty",
                defaultValue: "No digits entered"
            )
        }
        return AppStrings.format(
            "onboarding.invite.code.digit_count",
            defaultValue: "%@, %d of 6 digits",
            String(viewModel.code),
            codeCharacters.count
        )
    }

    private func digitSlot(at index: Int) -> some View {
        let hasDigit = codeCharacters.indices.contains(index)
        let isCursor = index == codeCharacters.count && !viewModel.isLoading
        return Text(hasDigit ? String(codeCharacters[index]) : "")
            .font(.zenMaruMedium(26, relativeTo: .title2))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: OnboardingLayout.controlMinHeight)
            .background(Color.onboardingSurfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.controlMd)
                    .stroke(
                        isCursor
                            ? Color.onboardingSelectionBorder
                            : Color.onboardingBorder,
                        lineWidth: isCursor ? 2 : 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlMd))
    }

    private func submitCode() {
        isFieldFocused = false
        viewModel.submitCode(onResolved: onResolved)
    }
}
