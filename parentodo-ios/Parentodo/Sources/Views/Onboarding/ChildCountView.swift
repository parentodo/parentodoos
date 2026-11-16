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
        ScrollView {
            VStack(spacing: DSSpacing.sectionGap) {
                VStack(alignment: .leading, spacing: DSSpacing.gapXs) {
                    Text(
                        AppStrings.onboarding(
                            "onboarding.child_count.title",
                            defaultValue: "How many children are you planning for?"
                        )
                    )
                    .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
                    .foregroundStyle(DSColor.inkHeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                    Text(
                        AppStrings.onboarding(
                            "onboarding.child_count.subtitle",
                            defaultValue: "Include children who are not born yet."
                        )
                    )
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                    .foregroundStyle(DSColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: OnboardingLayout.contentMaxWidth, alignment: .leading)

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
                                AppStrings.onboarding(
                                    "onboarding.child_count.more.label",
                                    defaultValue: "Number of children"
                                )
                            )
                            .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                            .foregroundStyle(DSColor.inkHeading)

                            Text(
                                AppStrings.onboarding(
                                    "onboarding.child_count.more.hint",
                                    defaultValue: "Choose from 3 to 9 child profiles."
                                )
                            )
                            .font(.zenMaru(DSFont.caption, relativeTo: .callout))
                            .foregroundStyle(DSColor.inkSecondary)
                        }
                    }
                    .padding(.horizontal, DSSpacing.componentPaddingXLg)
                    .padding(.vertical, DSSpacing.componentPaddingYMd)
                    .background(DSColor.fillMuted)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.panel))
                    .accessibilityIdentifier("onboarding-child-count-stepper")
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                }

                if isInvited {
                    Label {
                        Text(
                            AppStrings.onboarding(
                                "onboarding.invite.confirmed",
                                defaultValue: "Your family invitation is confirmed."
                            )
                        )
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .callout))
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                    }
                    .foregroundStyle(DSColor.inkHeading)
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth, alignment: .leading)
                    .padding(DSSpacing.componentPaddingXSm)
                    .background(DSColor.fillCream)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.card))
                    .accessibilityIdentifier("onboarding-invite-confirmed")
                }

                VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                    Text(
                        AppStrings.onboarding("onboarding.parent_name.label", defaultValue: "Your name")
                    )
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                    .foregroundStyle(DSColor.inkSecondary)

                    TextField(
                        AppStrings.home("activity.actor.parent", defaultValue: "Parent"),
                        text: $parentName
                    )
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(DSColor.inkHeading)
                    .frame(minHeight: DSControlHeight.field)
                    .background(
                        RoundedRectangle(cornerRadius: DSRadius.controlLg)
                            .stroke(DSColor.strokeControl, lineWidth: 1)
                    )
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .accessibilityLabel(
                        AppStrings.onboarding("onboarding.parent_name.label", defaultValue: "Your name")
                    )
                    .accessibilityIdentifier("onboarding-parent-name")
                }
                .frame(maxWidth: OnboardingLayout.contentMaxWidth, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, OnboardingLayout.screenMargin)
            .padding(.top, OnboardingLayout.pageTitleTopInset)
            .padding(.bottom, DSSpacing.gapXl)
        }
        .background(DSColor.surfacePage)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DualBottomButtons(
                backTitle: AppStrings.common("app.action.back", defaultValue: "Back"),
                nextTitle: AppStrings.common("app.action.next", defaultValue: "Next"),
                nextIdentifier: "dual-next",
                nextDisabled: !state.hasSelectedChildCount,
                onBack: onBack,
                onNext: moveToProfiles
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
                label: AppStrings.onboarding("onboarding.child_count.one", defaultValue: "1 child"),
                illustration: .singleBaby,
                imageAssetName: "child_single"
            ),
            ChildCountOption(
                id: "twins",
                count: 2,
                isTwins: true,
                label: AppStrings.onboarding("onboarding.child_count.twins", defaultValue: "Twins"),
                illustration: .twins,
                imageAssetName: "child_twins"
            ),
            ChildCountOption(
                id: "two_kids",
                count: 2,
                isTwins: false,
                label: AppStrings.onboarding("onboarding.child_count.two", defaultValue: "2 children"),
                illustration: .twoKids,
                imageAssetName: "child_two_kids"
            ),
            ChildCountOption(
                id: "more",
                count: 3,
                isTwins: false,
                label: AppStrings.onboarding("onboarding.child_count.more", defaultValue: "3 or more children"),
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
                ? AppStrings.onboarding("onboarding.selection.selected", defaultValue: "Selected")
                : AppStrings.onboarding("onboarding.selection.not_selected", defaultValue: "Not selected")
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
