import SwiftUI

// MARK: - Tutorial Page Definitions

private enum TutorialPageType {
    case introText        // complete_d: text-only intro
    case rescheduleDemo   // complete_a: reschedule feature mock UI
    case fuzzyDateDemo    // complete_c: fuzzy date registration mock UI
    case dateBasedDemo    // complete_b: date-based management mock UI (final)
}

private struct TutorialPageData {
    let type: TutorialPageType
    let title: String
}

// MARK: - TutorialView

struct TutorialView: View {
    @Environment(AppState.self) private var appState
    @State private var currentPage = 0

    private let pages: [TutorialPageData] = [
        TutorialPageData(
            type: .introText,
            title: "Before we begin,\nlet us show you\nhow it works"
        ),
        TutorialPageData(
            type: .rescheduleDemo,
            title: "Incomplete todos will be\nmoved to \"Rescheduled\""
        ),
        TutorialPageData(
            type: .fuzzyDateDemo,
            title: "You can register todos\nwith fuzzy dates like\n\"sometime this week\""
        ),
        TutorialPageData(
            type: .dateBasedDemo,
            title: "Of course, you can also\nmanage dated todos normally"
        )
    ]

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // Title
                tutorialTitle

                // Mock UI content for pages 2-4
                mockContentView

                Spacer()

                // Page indicator (hidden on intro page per Figma)
                pageIndicator

                // Bottom buttons
                bottomButtons
            }
        }
    }

    private var currentTutorialPage: TutorialPageData {
        pages[currentPage]
    }

    private var tutorialTitle: some View {
        Text(currentTutorialPage.title)
            .font(.system(size: 22, weight: .bold))
            .foregroundColor(
                currentTutorialPage.type == .introText
                    ? .parentodoPinkDark
                    : .primary
            )
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
    }

    @ViewBuilder
    private var pageIndicator: some View {
        if currentTutorialPage.type != .introText {
            HStack(spacing: 8) {
                ForEach(0..<pages.count, id: \.self) { index in
                    Circle()
                        .fill(index == currentPage ? Color.parentodoPinkDark : Color.gray.opacity(0.3))
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private var mockContentView: some View {
        switch currentTutorialPage.type {
        case .introText:
            EmptyView()
        case .rescheduleDemo:
            TutorialMockReschedule()
                .padding(.horizontal, 24)
        case .fuzzyDateDemo:
            TutorialMockFuzzyDate()
                .padding(.horizontal, 24)
        case .dateBasedDemo:
            TutorialMockDateBased()
                .padding(.horizontal, 24)
        }
    }

    @ViewBuilder
    private var bottomButtons: some View {
        if currentPage == pages.count - 1 {
            // Final page: single action button
            BottomActionButton(title: "Let's get started", identifier: "tutorial-start") {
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
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.primary)

            if let count {
                Text("\(count)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary.opacity(0.6))
            }

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.primary.opacity(0.4))
            }

            if let dateLabel {
                Text(dateLabel)
                    .font(.system(size: 14))
                    .foregroundColor(.primary)
            }

            Spacer()

            if showsAddControl {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18))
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
                    .font(.system(size: 14))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Spacer()

                if let dateString {
                    Text(dateString)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                if let timeString {
                    Text(timeString)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.primary.opacity(0.7))
                }

                if showCalendarIcon {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 14))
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
        .background(Color.white)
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
