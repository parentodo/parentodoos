import SwiftUI

// MARK: - Tutorial Page Definitions

private struct TutorialPageData {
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
            titleKey: "tutorial.intro.title",
            titleFallback: "Before we begin,\nlet us show you\nhow it works",
            assetName: nil
        ),
        TutorialPageData(
            titleKey: "tutorial.reschedule.title",
            titleFallback: "Incomplete todos will be\nmoved to \"Rescheduled\"",
            assetName: "tutorial_reschedule"
        ),
        TutorialPageData(
            titleKey: "tutorial.rollover.title",
            titleFallback: "When the day changes,\ntheir dates move with it",
            assetName: "tutorial_rollover"
        ),
        TutorialPageData(
            titleKey: "tutorial.fuzzy.title",
            titleFallback: "You can register todos with\nfuzzy dates like\n\"sometime this week\"",
            assetName: "tutorial_fuzzy_date"
        ),
        TutorialPageData(
            titleKey: "tutorial.dateBased.title",
            titleFallback: "Of course, you can also\nmanage dated todos normally",
            assetName: "tutorial_date_based"
        )
    ]

    // Figma 1:4385: the illustration is 327x512.
    private static let illustrationWidth: CGFloat = 327

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DSColor.surfacePage)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                DSActionBar(actions)
            }
    }

    @ViewBuilder
    private var content: some View {
        if let assetName = currentTutorialPage.assetName {
            VStack(spacing: 0) {
                tutorialTitle
                Image(assetName)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: Self.illustrationWidth)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .padding(.top, DSSpacing.space24)
        } else {
            // Figma 1:4405 centers the title on the whole 812 frame, not on the area above the bar.
            tutorialTitle
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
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
        .dsText(.titleSection, ink: currentTutorialPage.assetName == nil ? .brand : .heading)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, DSSpacing.space24)
    }

    private var actions: [DSRoleAction] {
        if currentPage == pages.count - 1 {
            return [
                DSRoleAction(.primary, DSAction(
                    AppStrings.common("tutorial.start.action", defaultValue: "Let's get started"),
                    accessibilityIdentifier: "tutorial-start"
                ) {
                    appState.currentFlow = .main
                })
            ]
        }
        return [
            DSRoleAction(.primary, DSAction(
                AppStrings.common("app.action.back", defaultValue: "Back"),
                accessibilityIdentifier: "tutorial-back"
            ) {
                if currentPage > 0 {
                    withAnimation { currentPage -= 1 }
                }
            }),
            DSRoleAction(.primary, DSAction(
                AppStrings.common("app.action.next", defaultValue: "Next"),
                accessibilityIdentifier: "tutorial-next"
            ) {
                withAnimation { currentPage += 1 }
            })
        ]
    }
}
