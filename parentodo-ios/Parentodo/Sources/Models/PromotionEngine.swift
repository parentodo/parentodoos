import Foundation

// MARK: - Promotion Trigger

/// What caused a track promotion.
enum PromotionTrigger: String, Sendable {
    case auto
    case manual
}

// MARK: - Promotion Result

/// Result of a track promotion evaluation.
struct PromotionResult: Sendable {
    let todoId: String
    let fromTrack: ReminderTrack
    let toTrack: ReminderTrack
    let trigger: PromotionTrigger
    let timestamp: Date
}

// MARK: - Promotion Engine

/// Evaluates auto-promotion conditions and handles manual promotion.
/// All promotions are Track 2 → Track 1 only (enforced via TrackClassifier).
enum PromotionEngine {

    // MARK: Auto-Promotion

    /// Check whether a Track 2 todo should be auto-promoted to Track 1.
    ///
    /// Triggers:
    /// - Pre-Event Countdown: remaining ≤ 20% of window duration
    /// - True Fuzzy Window: windowEnd - today ≤ 7 days
    /// - Calendar Month Anchor: days until month end ≤ 7
    ///
    /// Returns nil if no promotion is needed or if todo is already Track 1.
    static func checkAutoPromotion(todo: Todo, today: Date) -> PromotionResult? {
        let currentTrack = TrackClassifier.classify(todo: todo)
        guard currentTrack == .track2Briefing else { return nil }
        guard TrackClassifier.canPromote(from: .track2Briefing, to: .track1Individual) else { return nil }
        guard let taskType = todo.taskType else { return nil }

        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: today)

        guard let startDate = date(from: todo.windowStart),
              let endDate = date(from: todo.windowEnd) else {
            return nil
        }

        let totalDays = max(1, calendar.dateComponents([.day], from: startDate, to: endDate).day ?? 1)
        let remainingDays = max(0, calendar.dateComponents([.day], from: todayStart, to: endDate).day ?? 0)

        guard shouldAutoPromote(
            taskType: taskType,
            totalDays: totalDays,
            remainingDays: remainingDays,
            todayStart: todayStart,
            calendar: calendar
        ) else {
            return nil
        }

        return promotionResult(
            for: todo,
            fromTrack: .track2Briefing,
            trigger: .auto,
            timestamp: today
        )
    }

    private static func shouldAutoPromote(
        taskType: TaskType,
        totalDays: Int,
        remainingDays: Int,
        todayStart: Date,
        calendar: Calendar
    ) -> Bool {
        switch taskType {
        case .preEventCountdown:
            let threshold = Double(totalDays) * 0.20
            return Double(remainingDays) <= threshold
        case .trueFuzzyWindow:
            return remainingDays <= 7
        case .calendarMonthAnchor:
            return daysUntilEndOfMonth(from: todayStart, calendar: calendar)
                .map { $0 <= 7 } ?? false
        case .hardLegalDeadline, .dailyRecurringHabit, .annualCalendarEvent:
            return false
        }
    }

    // MARK: Manual Promotion

    /// Manually promote any Track 2 todo to Track 1.
    /// Returns nil if the todo is already Track 1 (no-op).
    static func promoteManually(todo: Todo, today: Date) -> PromotionResult? {
        let currentTrack = TrackClassifier.classify(todo: todo)
        guard TrackClassifier.canPromote(from: currentTrack, to: .track1Individual) else { return nil }

        return promotionResult(
            for: todo,
            fromTrack: currentTrack,
            trigger: .manual,
            timestamp: today
        )
    }

    // MARK: - Private Helpers

    private static func promotionResult(
        for todo: Todo,
        fromTrack: ReminderTrack,
        trigger: PromotionTrigger,
        timestamp: Date
    ) -> PromotionResult {
        PromotionResult(
            todoId: todo.id,
            fromTrack: fromTrack,
            toTrack: .track1Individual,
            trigger: trigger,
            timestamp: timestamp
        )
    }

    private static func date(from string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        return formatter.date(from: string)
    }

    private static func daysUntilEndOfMonth(from date: Date, calendar: Calendar) -> Int? {
        guard let monthRange = calendar.range(of: .day, in: .month, for: date),
              let lastDay = calendar.date(
                  from: DateComponents(
                      year: calendar.component(.year, from: date),
                      month: calendar.component(.month, from: date),
                      day: monthRange.upperBound - 1
                  )
              ) else {
            return nil
        }
        return calendar.dateComponents([.day], from: date, to: lastDay).day
    }
}
