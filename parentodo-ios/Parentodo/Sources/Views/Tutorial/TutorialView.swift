import SwiftUI

// MARK: - Tutorial Page Definitions

private enum TutorialPageType {
    case introText
    case rescheduleDemo
    case rolloverDemo
    case fuzzyDateDemo
    case dateBasedDemo
}

private struct TutorialPageData {
    let type: TutorialPageType
    let titleKey: String
    let titleFallback: String
    let assetName: String?
}

// MARK: - TutorialView

struct TutorialView: View {
    @Environment(AppState.self) private var appState
    @State private var currentPage = 0

    private let pages: [TutorialPageData] = [
        TutorialPageData(
            type: .introText,
            titleKey: "tutorial.intro.title",
            titleFallback: "Before we begin,\nlet us show you\nhow it works",
            assetName: nil
        ),
        TutorialPageData(
            type: .rescheduleDemo,
            titleKey: "tutorial.reschedule.title",
            titleFallback: "Incomplete todos will be\nmoved to \"Rescheduled\"",
            assetName: "tutorial_reschedule"
        ),
        TutorialPageData(
            type: .rolloverDemo,
            titleKey: "tutorial.rollover.title",
            titleFallback: "When the day changes,\ntheir dates move with it",
            assetName: "tutorial_rollover"
        ),
        TutorialPageData(
            type: .fuzzyDateDemo,
            titleKey: "tutorial.fuzzy.title",
            titleFallback: "You can register todos with\nfuzzy dates like\n\"sometime this week\"",
            assetName: "tutorial_fuzzy_date"
        ),
        TutorialPageData(
            type: .dateBasedDemo,
            titleKey: "tutorial.dateBased.title",
            titleFallback: "Of course, you can also\nmanage dated todos normally",
            assetName: "tutorial_date_based"
        )
    ]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: DSSpacing.gapXl) {
                tutorialTitle
                illustration
            }
            .padding(.top, 68)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.onboardingSurface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomButtons
        }
    }

    @ViewBuilder
    private var illustration: some View {
        if let assetName = currentTutorialPage.assetName {
            Image(assetName)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 327)
                .accessibilityHidden(true)
        } else {
            EmptyView()
        }
    }

    private var currentTutorialPage: TutorialPageData {
        pages[currentPage]
    }

    private var tutorialTitle: some View {
        Text(
            AppStrings.common(
                currentTutorialPage.titleKey,
                defaultValue: currentTutorialPage.titleFallback
            )
        )
        .font(.zenMaru(20, relativeTo: .title3))
        .foregroundStyle(
            currentTutorialPage.type == .introText
                ? Color.onboardingPrimaryActionBackground
                : Color.onboardingHeadingText
        )
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, DSSpacing.gapXl)
    }

    @ViewBuilder
    private var bottomButtons: some View {
        if currentPage == pages.count - 1 {
            BottomActionButton(
                title: AppStrings.common("tutorial.start.action", defaultValue: "Let's get started"),
                identifier: "tutorial-start"
            ) {
                appState.currentFlow = .att
            }
        } else {
            // Non-final pages: dual buttons
            DualBottomButtons(
                backTitle: AppStrings.common("app.action.back", defaultValue: "Back"),
                nextTitle: AppStrings.common("app.action.next", defaultValue: "Next"),
                backIdentifier: "tutorial-back",
                nextIdentifier: "tutorial-next",
                onBack: {
                    if currentPage > 0 {
                        withAnimation { currentPage -= 1 }
                    }
                },
                onNext: {
                    withAnimation { currentPage += 1 }
                }
            )
        }
    }
}
