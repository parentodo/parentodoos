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
            title: "はじめる前に\n使い方を少しだけ\n案内します"
        ),
        TutorialPageData(
            type: .rescheduleDemo,
            title: "期限内に「完了」しなかった\nやることは「リスケ」に移動します"
        ),
        TutorialPageData(
            type: .fuzzyDateDemo,
            title: "今週のどこか、来週のどこか\n「どこかのまま」で\nやることが登録できます"
        ),
        TutorialPageData(
            type: .dateBasedDemo,
            title: "もちろん日付が決まった\nやることも普通に管理できます"
        )
    ]

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // Title
                Text(pages[currentPage].title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(
                        pages[currentPage].type == .introText
                            ? .parentodoPinkDark
                            : .primary
                    )
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)

                // Mock UI content for pages 2-4
                mockContentView

                Spacer()

                // Page indicator (hidden on intro page per Figma)
                if pages[currentPage].type != .introText {
                    HStack(spacing: 8) {
                        ForEach(0..<pages.count, id: \.self) { index in
                            Circle()
                                .fill(index == currentPage ? Color.parentodoPinkDark : Color.gray.opacity(0.3))
                                .frame(width: 8, height: 8)
                        }
                    }
                    .padding(.bottom, 8)
                }

                // Bottom buttons
                bottomButtons
            }
        }
    }

    @ViewBuilder
    private var mockContentView: some View {
        switch pages[currentPage].type {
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
            BottomActionButton(title: "さあ、はじめましょう") {
                appState.currentFlow = .main
            }
        } else {
            // Non-final pages: dual buttons
            DualBottomButtons(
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
    var dateLabel: String? = nil
    var showAddButton: Bool = true
    var showChevron: Bool = false
    var count: Int? = nil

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

            if showAddButton {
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
    var timeString: String? = nil
    var dateString: String? = nil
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
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Page 2: Reschedule Demo (complete_a)

private struct TutorialMockReschedule: View {
    var body: some View {
        MockCardContainer {
            // Reschedule header
            MockSectionHeader(
                title: "リスケ",
                showAddButton: false,
                showChevron: true,
                count: 9
            )
            Divider().padding(.leading, 14)

            // Today section
            MockSectionHeader(title: "今日", dateLabel: "10/16 水")
            MockTodoRow(
                title: "キッズカフェ",
                avatarColor: .parentodoPink
            )

            // Tomorrow section
            MockSectionHeader(title: "明日", dateLabel: "10/17 木")
            Divider().padding(.leading, 14)

            // This week section
            MockSectionHeader(title: "今週")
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
            MockSectionHeader(title: "今週")
            Divider().padding(.leading, 14)

            // Next week section
            MockSectionHeader(title: "来週")
            MockTodoRow(
                title: "キッズカフェ",
                avatarColor: .parentodoPink,
                showCalendarIcon: true
            )

            // This month section
            MockSectionHeader(title: "今月", dateLabel: "10月", showAddButton: true)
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
            MockSectionHeader(title: "今日", dateLabel: "10/16 水")
            MockTodoRow(
                title: "振り込み",
                avatarColor: .parentodoPinkDark,
                timeString: "10:00"
            )

            // Tomorrow section
            MockSectionHeader(title: "明日", dateLabel: "10/17 水")
            MockTodoRow(
                title: "会議",
                avatarColor: .parentodoPinkDark,
                timeString: "8:30"
            )

            // This week section
            MockSectionHeader(title: "今週")
            MockTodoRow(
                title: "授業参観",
                avatarColor: .parentodoPink,
                timeString: "9:30",
                dateString: "10.18"
            )
            MockTodoRow(
                title: "月謝",
                avatarColor: .parentodoPink,
                dateString: "10.20 日"
            )
        }
        .padding(.top, 8)
    }
}
