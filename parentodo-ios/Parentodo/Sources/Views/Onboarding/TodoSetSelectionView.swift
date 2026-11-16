import SwiftUI

struct GuideSelectionView: View {
    @Bindable var state: OnboardingState
    var isCompleting = false
    var onBack: () -> Void
    var onComplete: () -> Void

    @State private var previewGuide: Guide?

    private let guides = GuideLoader.loadAll()

    private var availableGuides: [Guide] {
        guard !state.children.isEmpty else { return guides }
        return guides.filter { guide in
            state.children.contains { guide.isApplicable(to: $0) }
        }
    }

    private var selectedGuideCount: Int {
        state.selectedGuides.count
    }

    private var selectionSummary: String {
        guard selectedGuideCount > 0 else {
            return AppStrings.onboarding(
                "onboarding.guides.required",
                defaultValue: "Choose at least one Guide. Each Guide adds related Todos to matching child profiles."
            )
        }
        return AppStrings.format(
            "Onboarding", "onboarding.guides.selection_summary",
            defaultValue: "%d Guides will add Todos to matching child profiles.",
            selectedGuideCount
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            backHeader

            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.space24) {
                    VStack(alignment: .leading, spacing: DSSpacing.space8) {
                        Text(
                            AppStrings.onboarding(
                                "onboarding.guides.choose_title",
                                defaultValue: "Choose help for your family"
                            )
                        )
                        .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
                        .foregroundStyle(DSColor.inkHeading)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.onboarding(
                                "onboarding.guides.choose_subtitle",
                                defaultValue: "Select Guides to add useful Todos for the child profiles you entered."
                            )
                        )
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                        .foregroundStyle(DSColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                        Text(selectionSummary)
                            .font(.zenMaru(DSFont.caption, relativeTo: .callout))
                            .foregroundStyle(
                                selectedGuideCount > 0
                                    ? DSColor.inkBody
                                    : DSColor.inkSecondary
                            )
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("onboarding-guide-selection-summary")
                    }
                    .frame(maxWidth: OnboardingLayout.contentMaxWidth)

                    if availableGuides.isEmpty {
                        OnboardingInlineError(
                            message: AppStrings.onboarding(
                                "onboarding.guides.none_available",
                                defaultValue: "No Guides are available for these child profiles yet."
                            ),
                            identifier: "onboarding-guides-empty"
                        )
                    } else {
                        VStack(spacing: DSSpacing.space16) {
                            ForEach(availableGuides) { guide in
                                GuideSelectionCard(
                                    guide: guide,
                                    isSelected: state.selectedGuides.contains(guide.id),
                                    targetText: targetText(for: guide),
                                    onPreview: { previewGuide = guide },
                                    onToggle: { toggleSelection(for: guide) }
                                )
                            }
                        }
                        .frame(maxWidth: OnboardingLayout.contentMaxWidth)
                        .disabled(isCompleting)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, DSSpacing.space24)
                .padding(.top, DSSpacing.space24)
                .padding(.bottom, DSSpacing.space24)
            }
        }
        .background(DSColor.surfacePage)
        .navigationBarBackButtonHidden()
        .onAppear(perform: removeUnavailableSelections)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OnboardingBottomBar(
                title: nextButtonTitle,
                loadingTitle: AppStrings.onboarding("onboarding.state.saving", defaultValue: "Saving..."),
                identifier: "onboarding-guide-next",
                isDisabled: selectedGuideCount == 0,
                isLoading: isCompleting,
                disabledReason: AppStrings.onboarding(
                    "onboarding.guides.required_short",
                    defaultValue: "Choose at least one Guide to continue."
                ),
                action: onComplete
            )
        }
        .sheet(item: $previewGuide) { guide in
            GuideTodoTitlePreview(
                guide: guide,
                primaryTitle: previewPrimaryTitle(for: guide),
                primaryIdentifier: "onboarding-guide-preview-confirm",
                closeTitle: AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                closeIdentifier: "onboarding-guide-preview-close",
                onPrimary: {
                    toggleSelection(for: guide)
                    previewGuide = nil
                },
                onClose: { previewGuide = nil }
            )
        }
    }

    private var nextButtonTitle: String {
        guard !isCompleting else {
            return AppStrings.onboarding("onboarding.state.saving", defaultValue: "Saving...")
        }
        if selectedGuideCount == 1 {
            return AppStrings.onboarding("onboarding.guides.add_one", defaultValue: "Add 1 Guide")
        }
        return AppStrings.format(
            "Onboarding", "onboarding.guides.add_many",
            defaultValue: "Add %d Guides",
            selectedGuideCount
        )
    }

    private func targetText(for guide: Guide) -> String {
        guard !state.children.isEmpty else {
            return AppStrings.onboarding(
                "onboarding.guides.target.generic",
                defaultValue: "Applies to matching child profiles"
            )
        }
        let count = state.children.filter { guide.isApplicable(to: $0) }.count
        return AppStrings.format(
            "Onboarding", "onboarding.guides.target.count",
            defaultValue: "Applies to %d child profiles",
            count
        )
    }

    private func previewPrimaryTitle(for guide: Guide) -> String {
        if state.selectedGuides.contains(guide.id) {
            return AppStrings.settings("settings.guide.remove", defaultValue: "Remove")
        }
        return AppStrings.common("app.action.add", defaultValue: "Add")
    }

    private func removeUnavailableSelections() {
        state.keepOnlyGuides(withIDs: Set(availableGuides.map(\.id)))
    }

    private func toggleSelection(for guide: Guide) {
        if state.selectedGuides.contains(guide.id) {
            state.selectedGuides.remove(guide.id)
        } else {
            state.selectedGuides.insert(guide.id)
        }
    }
}

private extension GuideSelectionView {
    private var backHeader: some View {
        HStack {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .foregroundStyle(DSColor.inkBody)
                    .frame(width: 32, height: 32)
                    .background(DSColor.surfacePage)
                    .clipShape(Circle())
                    .frame(
                        width: OnboardingLayout.touchTarget,
                        height: OnboardingLayout.touchTarget
                    )
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .disabled(isCompleting)
            .accessibilityIdentifier("onboarding-back")
            .accessibilityLabel(
                AppStrings.common("app.action.back", defaultValue: "Back")
            )

            Spacer()
        }
        .padding(.horizontal, DSSpacing.space24)
        .padding(.top, DSSpacing.space8)
    }
}
