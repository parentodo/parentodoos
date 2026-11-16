import SwiftUI

// MARK: - Progress

enum OnboardingStage: Int, CaseIterable {
    case family = 1
    case children
    case guides
    case completion

    static let totalCount = allCases.count

    var title: String {
        switch self {
        case .family:
            return AppStrings.onboarding("onboarding.progress.family", defaultValue: "Family participation")
        case .children:
            return AppStrings.onboarding("onboarding.progress.children", defaultValue: "Child information")
        case .guides:
            return AppStrings.onboarding("onboarding.progress.guides", defaultValue: "Choose Guides")
        case .completion:
            return AppStrings.onboarding("onboarding.progress.completion", defaultValue: "Ready to go")
        }
    }

    var progressText: String {
        AppStrings.format(
            "Onboarding", "onboarding.progress.step",
            defaultValue: "Step %d of %d",
            rawValue,
            Self.totalCount
        )
    }
}

struct OnboardingHeader: View {
    let stage: OnboardingStage
    let onBack: () -> Void
    var showsBackButton = true
    var isBackDisabled = false

    var body: some View {
        VStack(spacing: DSSpacing.gapSm) {
            HStack(alignment: .center) {
                if showsBackButton {
                    Button(action: onBack) {
                        Label(
                            AppStrings.common("app.action.back", defaultValue: "Back"),
                            systemImage: "chevron.left"
                        )
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                        .labelStyle(.titleAndIcon)
                    }
                    .foregroundStyle(
                        isBackDisabled
                            ? DSColor.inkSecondary
                            : DSColor.fillPrimary
                    )
                    .frame(minWidth: OnboardingLayout.touchTarget, minHeight: OnboardingLayout.touchTarget)
                    .disabled(isBackDisabled)
                    .accessibilityIdentifier("onboarding-back")
                    .accessibilityHint(
                        isBackDisabled
                            ? AppStrings.onboarding(
                                "onboarding.state.wait",
                                defaultValue: "Please wait while setup is saved."
                            )
                            : ""
                    )
                } else {
                    Color.clear
                        .frame(width: OnboardingLayout.touchTarget, height: OnboardingLayout.touchTarget)
                        .accessibilityHidden(true)
                }

                Spacer()

                Text(stage.progressText)
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundStyle(DSColor.inkSecondary)
                    .accessibilityLabel(stage.progressText)
            }

            ProgressView(value: Double(stage.rawValue), total: Double(OnboardingStage.totalCount))
                .tint(DSColor.fillPrimary)
                .accessibilityHidden(true)

            Text(stage.title)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .foregroundStyle(DSColor.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .padding(.top, OnboardingLayout.headerTopPadding)
        .padding(.bottom, OnboardingLayout.headerBottomPadding)
        .background(DSColor.surfacePage)
    }
}

// MARK: - Actions

struct OnboardingPrimaryActionButton: View {
    let title: String
    var identifier: String
    var isDisabled = false
    var isLoading = false
    var disabledReason: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.gapSm) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(DSColor.inkOnPrimary)
                }
                Text(title)
                    .font(.zenMaru(DSFont.body, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: OnboardingLayout.controlMinHeight)
            .padding(.horizontal, DSSpacing.componentPaddingXLg)
            .padding(.vertical, DSSpacing.componentPaddingYSm)
            .foregroundStyle(
                isDisabled
                    ? DSColor.inkSecondary
                    : DSColor.inkOnPrimary
            )
            .background(
                isDisabled
                    ? DSColor.fillPrimaryDisabled
                    : DSColor.fillPrimary
            )
            .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
        }
        .disabled(isDisabled || isLoading)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
        .accessibilityHint(disabledReason ?? "")
        .accessibilityValue(isLoading ? AppStrings.onboarding("onboarding.state.saving", defaultValue: "Saving") : "")
    }
}

struct OnboardingBottomBar: View {
    let title: String
    var loadingTitle: String = AppStrings.onboarding("onboarding.state.saving", defaultValue: "Saving...")
    var identifier: String = "onboarding-primary-action"
    var isDisabled = false
    var isLoading = false
    var disabledReason: String?
    var action: () -> Void

    var body: some View {
        OnboardingPrimaryActionButton(
            title: isLoading ? loadingTitle : title,
            identifier: identifier,
            isDisabled: isDisabled,
            isLoading: isLoading,
            disabledReason: disabledReason,
            action: action
        )
        .frame(maxWidth: OnboardingLayout.contentMaxWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .padding(.top, DSSpacing.componentPaddingYSm)
        .padding(.bottom, DSSpacing.componentPaddingXLg)
        .background(DSColor.surfacePage)
    }
}

struct OnboardingSecondaryActionButton: View {
    let title: String
    var identifier: String
    var systemImage: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.gapSm) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: OnboardingLayout.touchTarget)
            .padding(.horizontal, DSSpacing.componentPaddingXSm)
            .padding(.vertical, DSSpacing.gapSm)
            .foregroundStyle(DSColor.fillPrimary)
            .background(DSColor.surfacePage)
            .overlay(
                RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius)
                    .stroke(DSColor.strokeSelection, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
    }
}

struct OnboardingInlineError: View {
    let message: String
    var identifier: String
    var accessibilityMessage: String?

    init(
        message: String,
        identifier: String = "onboarding-inline-error",
        accessibilityMessage: String? = nil
    ) {
        self.message = message
        self.identifier = identifier
        self.accessibilityMessage = accessibilityMessage
    }

    var body: some View {
        Label {
            Text(message)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .callout))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
        }
        .foregroundStyle(DSColor.inkAccent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(identifier)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityMessage ?? message)
    }
}
