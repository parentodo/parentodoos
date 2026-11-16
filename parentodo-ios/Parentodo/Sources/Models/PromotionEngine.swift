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
    /// - Calendar Month Anchor: within the target window and ≤ 7 days until its Gregorian month end
    ///
    /// Returns nil if no promotion is needed or if todo is already Track 1.
    static func checkAutoPromotion(
        todo: Todo,
        today: Date,
        calendar: Calendar = .current
    ) -> PromotionResult? {
        let currentTrack = TrackClassifier.classify(todo: todo)
        guard currentTrack == .track2Briefing else { return nil }
        guard TrackClassifier.canPromote(from: .track2Briefing, to: .track1Individual) else { return nil }
        guard let taskType = todo.taskType else { return nil }

        let calendar = NotificationCivilDate.calendar(in: calendar.timeZone)
        guard let startDate = NotificationCivilDate.parse(todo.windowStart, timeZone: calendar.timeZone),
              let endDate = NotificationCivilDate.parse(todo.windowEnd, timeZone: calendar.timeZone),
              startDate <= endDate else {
            return nil
        }

        guard shouldAutoPromote(
            taskType: taskType,
            today: today,
            window: DateInterval(start: startDate, end: endDate),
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
        today: Date,
        window: DateInterval,
        calendar: Calendar
    ) -> Bool {
        let todayStart = calendar.startOfDay(for: today)
        let totalDays = max(1, calendar.dateComponents([.day], from: window.start, to: window.end).day ?? 1)
        let remainingDays = max(0, calendar.dateComponents([.day], from: todayStart, to: window.end).day ?? 0)
        switch taskType {
        case .preEventCountdown:
            let threshold = Double(totalDays) * 0.20
            return Double(remainingDays) <= threshold
        case .trueFuzzyWindow:
            return remainingDays <= 7
        case .calendarMonthAnchor:
            guard todayStart >= window.start,
                  let targetMonth = calendar.dateInterval(of: .month, for: window.start),
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: targetMonth.end),
                  let remaining = calendar.dateComponents([.day], from: todayStart, to: lastDay).day else {
                return false
            }
            if todayStart <= window.end { return (0...7).contains(remaining) }
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: window.end),
                  let graceEnd = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: nextDay),
                  let endRemaining = calendar.dateComponents([.day], from: window.end, to: lastDay).day else {
                return false
            }
            return (0...7).contains(endRemaining) && today < graceEnd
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

}
