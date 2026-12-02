import SwiftUI

struct GuideSelectionView: View {
    @Bindable var state: OnboardingState
    var isCompleting = false
    var guides: GuideService?
    var onBack: () -> Void
    var onComplete: () -> Void

    @State private var previewGuide: Guide?

    private var availableGuides: [Guide] {
        guides?.catalog(for: state.children) ?? []
    }

    private var selectedGuideCount: Int {
        state.selectedGuideCount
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
                VStack(spacing: DSSpacing.space36) {
                    VStack(spacing: DSSpacing.space8) {
                        Text(
                            AppStrings.onboarding(
                                "onboarding.guides.choose_title",
                                defaultValue: "Choose help for your family"
                            )
                        )
                        .dsText(.titleSection)
                        .accessibilityAddTraits(.isHeader)

                        Text(
                            AppStrings.onboarding(
                                "onboarding.guides.choose_subtitle",
                                defaultValue: "Select Guides to add useful Todos for the child profiles you entered."
                            )
                        )
                        .dsText(.bodySmall, ink: .secondary)
                        .fixedSize(horizontal: false, vertical: true)

                        Text(selectionSummary)
                            .dsText(.caption, ink: selectedGuideCount > 0 ? .body : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("onboarding-guide-selection-summary")
                    }
                    .multilineTextAlignment(.center)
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
                        VStack(spacing: DSSpacing.space24) {
                            ForEach(availableGuides) { guide in
                                GuideSelectionCard(
                                    guide: guide,
                                    isSelected: state.isGuideSelected(guide.id),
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
                .padding(.top, DSSpacing.space8)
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
                isDisabled: !state.guideSelectionComplete,
                isLoading: isCompleting,
                disabledReason: AppStrings.onboarding(
                    "onboarding.guides.required_short",
                    defaultValue: "Choose at least one Guide to continue."
                ),
                action: onComplete
            )
        }
        .sheet(item: $previewGuide) { guide in
            DSBottomSheet {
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
        let count = guides?.applicableChildCount(guideId: guide.id, children: state.children) ?? 0
        return AppStrings.format(
            "Onboarding", "onboarding.guides.target.count",
            defaultValue: "Applies to %d child profiles",
            count
        )
    }

    private func previewPrimaryTitle(for guide: Guide) -> String {
        if state.isGuideSelected(guide.id) {
            return AppStrings.settings("settings.guide.remove", defaultValue: "Remove")
        }
        return AppStrings.common("app.action.add", defaultValue: "Add")
    }

    private func removeUnavailableSelections() {
        state.keepOnlyGuides(in: availableGuides)
    }

    private func toggleSelection(for guide: Guide) {
        state.toggleGuide(guide.id)
    }
}

private extension GuideSelectionView {
    private var backHeader: some View {
        HStack {
            Button(action: onBack) {
                DSChevronGlyph(direction: .leading)
                    .frame(width: DSControlHeight.iconButton, height: DSControlHeight.iconButton)
                    .dsSurface(.backCircle(onPhoto: false))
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
        .padding(.top, DSSpacing.space16)
    }
}
