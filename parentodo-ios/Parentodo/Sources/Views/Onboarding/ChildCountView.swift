import SwiftUI

private struct ChildCountOption: Identifiable {
    let id: String
    let count: Int
    let isTwins: Bool
    let label: String
    let illustration: FeltDollIllustration.Variant
    let imageAssetName: String
}

struct ChildCountView: View {
    @Bindable var state: OnboardingState
    @Binding var parentName: String
    var onBack: () -> Void
    var isInvited = false

    var body: some View {
        VStack(spacing: 0) {
            OnboardingHeader(stage: .children, onBack: onBack)

            ScrollView {
                VStack(spacing: OnboardingLayout.sectionSpacing) {
                    VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                        NewEditSectionLabel(
                            title: AppStrings.localized("onboarding.parent_name.label", defaultValue: "Your name")
                        )
                        TextField(
                            AppStrings.localized("activity.actor.parent", defaultValue: "Parent"),
                            text: $parentName
                        )
                        .parentodoFont(16)
                        .padding(.horizontal, 16)
                        .frame(height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                        )
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .accessibilityLabel(
                            AppStrings.localized("onboarding.parent_name.label", defaultValue: "Your name")
                        )
                        .accessibilityIdentifier("onboarding-parent-name")
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth, alignment: .leading)

                    if isInvited {
                        Label {
                            Text(
                                AppStrings.localized(
                                    "onboarding.invite.confirmed",
                                    defaultValue: "Your family invitation is confirmed."
                                )
                            )
                            .font(.zenMaruMedium(14, relativeTo: .callout))
                            .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "checkmark.seal.fill")
                        }
                        .foregroundStyle(Color.onboardingPrimaryActionBackground)
                        .frame(maxWidth: OnboardingLayout.contentMaxWidth, alignment: .leading)
                        .padding(DSSpacing.componentPaddingXSm)
                        .background(Color.onboardingSurfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlMd))
                        .accessibilityIdentifier("onboarding-invite-confirmed")
                    }

                    VStack(spacing: DSSpacing.gapSm) {
                        Text(
                            AppStrings.localized(
                                "onboarding.child_count.title",
                                defaultValue: "How many children are you planning for?"
                            )
                        )
                        .font(.zenMaru(22, relativeTo: .title2))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.localized(
                                "onboarding.child_count.subtitle",
                                defaultValue: "Include children who are not born yet."
                            )
                        )
                        .font(.zenMaruRegular(15, relativeTo: .body))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)

                    VStack(spacing: DSSpacing.gapSm) {
                        ForEach(options) { option in
                            childCountButton(for: option)
                        }
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)

                    if state.hasSelectedChildCount,
                       state.selectedChildCount >= 3,
                       !state.isTwins {
                        Stepper(
                            value: countBinding,
                            in: 3...9
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(
                                    AppStrings.localized(
                                        "onboarding.child_count.more.label",
                                        defaultValue: "Number of children"
                                    )
                                )
                                .font(.zenMaruMedium(15, relativeTo: .body))
                                .foregroundStyle(.primary)

                                Text(
                                    AppStrings.localized(
                                        "onboarding.child_count.more.hint",
                                        defaultValue: "Choose from 3 to 9 child profiles."
                                    )
                                )
                                .font(.zenMaruRegular(13, relativeTo: .callout))
                                .foregroundStyle(Color.onboardingSecondaryText)
                            }
                        }
                        .padding(.horizontal, DSSpacing.componentPaddingXLg)
                        .padding(.vertical, DSSpacing.componentPaddingYMd)
                        .background(Color.onboardingSurfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.surfaceMd))
                        .overlay(
                            RoundedRectangle(cornerRadius: DSRadius.surfaceMd)
                                .stroke(Color.onboardingBorder, lineWidth: 1)
                        )
                        .accessibilityIdentifier("onboarding-child-count-stepper")
                        .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, OnboardingLayout.screenMargin)
                .padding(.top, OnboardingLayout.sectionSpacing)
                .padding(.bottom, DSSpacing.gapXl)
            }
        }
        .background(Color.onboardingSurface)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingBottomBar(
                title: AppStrings.localized(
                    "app.action.next",
                    defaultValue: "Next"
                ),
                identifier: "dual-next",
                isDisabled: !state.hasSelectedChildCount,
                disabledReason: AppStrings.localized(
                    "onboarding.child_count.disabled",
                    defaultValue: "Choose the number of children to continue."
                ),
                action: moveToProfiles
            )
        }
    }
}

private extension ChildCountView {
    private var options: [ChildCountOption] {
        [
            ChildCountOption(
                id: "single",
                count: 1,
                isTwins: false,
                label: AppStrings.localized(
                    "onboarding.child_count.one",
                    defaultValue: "1 child"
                ),
                illustration: .singleBaby,
                imageAssetName: "child_single"
            ),
            ChildCountOption(
                id: "two_kids",
                count: 2,
                isTwins: false,
                label: AppStrings.localized(
                    "onboarding.child_count.two",
                    defaultValue: "2 children"
                ),
                illustration: .twoKids,
                imageAssetName: "child_two_kids"
            ),
            ChildCountOption(
                id: "twins",
                count: 2,
                isTwins: true,
                label: AppStrings.localized(
                    "onboarding.child_count.twins",
                    defaultValue: "Twins"
                ),
                illustration: .twins,
                imageAssetName: "child_twins"
            ),
            ChildCountOption(
                id: "more",
                count: 3,
                isTwins: false,
                label: AppStrings.localized(
                    "onboarding.child_count.more",
                    defaultValue: "3 or more children"
                ),
                illustration: .twoKids,
                imageAssetName: "child_two_kids"
            )
        ]
    }

    private func childCountButton(for option: ChildCountOption) -> some View {
        let selected = isOptionSelected(option)
        return Button {
            state.selectChildCount(option.count, isTwins: option.isTwins)
        } label: {
            ChildCountCard(
                illustration: option.illustration,
                imageAssetName: option.imageAssetName,
                label: option.label,
                isSelected: selected
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding-child-count-\(option.id)")
        .accessibilityLabel(option.label)
        .accessibilityValue(
            selected
                ? AppStrings.localized(
                    "onboarding.selection.selected",
                    defaultValue: "Selected"
                )
                : AppStrings.localized(
                    "onboarding.selection.not_selected",
                    defaultValue: "Not selected"
                )
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var countBinding: Binding<Int> {
        Binding(
            get: { state.selectedChildCount },
            set: { state.selectChildCount($0, isTwins: false) }
        )
    }

    private func isOptionSelected(_ option: ChildCountOption) -> Bool {
        if option.isTwins {
            return state.isTwins
        }
        if option.id == "more" {
            return state.selectedChildCount >= 3 && !state.isTwins
        }
        return state.selectedChildCount == option.count && !state.isTwins
    }

    private func moveToProfiles() {
        guard state.hasSelectedChildCount else { return }
        state.prepareChildDrafts()
        state.currentChildIndex = 0
        state.step = .childProfile
    }
}
