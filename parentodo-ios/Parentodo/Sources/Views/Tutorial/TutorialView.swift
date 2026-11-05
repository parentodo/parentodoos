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
            AppStrings.localized(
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
                title: AppStrings.localized(
                    "tutorial.start.action",
                    defaultValue: "Let's get started"
                ),
                identifier: "tutorial-start"
            ) {
                appState.currentFlow = .att
            }
        } else {
            // Non-final pages: dual buttons
            DualBottomButtons(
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

// MARK: - Mock Section Header (read-only)

private struct MockSectionHeader: View {
    let title: String
    var dateLabel: String?
    var showsAddControl: Bool = true
    var showChevron: Bool = false
    var count: Int?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .parentodoFont(14, weight: .semibold)
                .foregroundColor(.primary)

            if let count {
                Text("\(count)")
                    .parentodoFont(13, weight: .medium)
                    .foregroundColor(.primary.opacity(0.6))
            }

            if showChevron {
                Image(systemName: "chevron.right")
                    .parentodoFont(10, weight: .medium)
                    .foregroundColor(.primary.opacity(0.4))
            }

            if let dateLabel {
                Text(dateLabel)
                    .parentodoFont(14)
                    .foregroundColor(.primary)
            }

            Spacer()

            if showsAddControl {
                Image(systemName: "plus.circle.fill")
                    .parentodoFont(18)
                    .foregroundColor(.parentodoPinkDark)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - Mock Todo Row (read-only)

private struct MockTodoRow: View {
    var title: String
    var avatarColor: Color = .parentodoPink
    var timeString: String?
    var dateString: String?
    var showCalendarIcon: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Figma: simple pink circle avatar (not FeltDollAvatar)
                Circle()
                    .fill(avatarColor)
                    .frame(width: 30, height: 30)

                Text(title)
                    .parentodoFont(14)
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Spacer()

                if let dateString {
                    Text(dateString)
                        .parentodoFont(12)
                        .foregroundColor(.secondary)
                }

                if let timeString {
                    Text(timeString)
                        .parentodoFont(13, weight: .medium)
                        .foregroundColor(.primary.opacity(0.7))
                }

                if showCalendarIcon {
                    Image(systemName: "calendar.badge.plus")
                        .parentodoFont(14)
                        .foregroundColor(.secondary.opacity(0.6))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            Divider().padding(.leading, 54)
        }
    }
}

// MARK: - Mock Card Container

private struct MockCardContainer<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(Color.parentodoCardBg)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Page 2: Reschedule Demo (complete_a)

private struct TutorialMockReschedule: View {
    var body: some View {
        MockCardContainer {
            // Reschedule header
            MockSectionHeader(
                title: "Rescheduled",
                showsAddControl: false,
                showChevron: true,
                count: 9
            )
            Divider().padding(.leading, 14)

            // Today section
            MockSectionHeader(title: "Today", dateLabel: "10/16 Wed")
            MockTodoRow(
                title: "Kids cafe",
                avatarColor: .parentodoPink
            )

            // Tomorrow section
            MockSectionHeader(title: "Tomorrow", dateLabel: "10/17 Thu")
            Divider().padding(.leading, 14)

            // This week section
            MockSectionHeader(title: "This Week")
            Divider().padding(.leading, 14)
        }
        .padding(.top, 8)
    }
}

// MARK: - Page 3: Fuzzy Date Demo (complete_c)

private struct TutorialMockFuzzyDate: View {
    var body: some View {
        MockCardContainer {
            // This week section (expanded)
            MockSectionHeader(title: "This Week")
            Divider().padding(.leading, 14)

            // Next week section
            MockSectionHeader(title: "Next Week")
            MockTodoRow(
                title: "Kids cafe",
                avatarColor: .parentodoPink,
                showCalendarIcon: true
            )

            // This month section
            MockSectionHeader(title: "This Month", dateLabel: "Oct", showsAddControl: true)
            Divider().padding(.leading, 14)
        }
        .padding(.top, 8)
    }
}

// MARK: - Page 4: Date-Based Demo (complete_b)

private struct TutorialMockDateBased: View {
    var body: some View {
        MockCardContainer {
            // Today section
            MockSectionHeader(title: "Today", dateLabel: "10/16 Wed")
            MockTodoRow(
                title: "Bank transfer",
                avatarColor: .parentodoPinkDark,
                timeString: "10:00"
            )

            // Tomorrow section
            MockSectionHeader(title: "Tomorrow", dateLabel: "10/17 Wed")
            MockTodoRow(
                title: "Meeting",
                avatarColor: .parentodoPinkDark,
                timeString: "8:30"
            )

            // This week section
            MockSectionHeader(title: "This Week")
            MockTodoRow(
                title: "Class visit",
                avatarColor: .parentodoPink,
                timeString: "9:30",
                dateString: "10.18"
            )
            MockTodoRow(
                title: "Tuition payment",
                avatarColor: .parentodoPink,
                dateString: "10.20 Sun"
            )
        }
        .padding(.top, 8)
    }
}
