import Foundation

/// Classifies todos into Track 1 (Individual Reminder) or Track 2 (Briefing)
/// based on their task type.
///
/// Safety-first principle: unknown, nil, or custom todos default to Track 1.
/// Track 1→Track 2 demotion is architecturally blocked.
enum TrackClassifier {

    /// Classify a todo's reminder track from its task type.
    ///
    /// - Parameter taskType: The task type from the guide bundle, or nil for custom/legacy todos.
    /// - Returns: The assigned reminder track.
    static func classify(_ taskType: TaskType?) -> ReminderTrack {
        guard let taskType else {
            // Safety default: unknown/nil → Track 1 (over-notify rather than miss)
            return .track1Individual
        }

        switch taskType {
        case .hardLegalDeadline, .dailyRecurringHabit:
            return .track1Individual
        case .trueFuzzyWindow, .preEventCountdown, .annualCalendarEvent, .calendarMonthAnchor:
            return .track2Briefing
        }
    }

    /// Classify a todo directly, using its taskType and guideId.
    ///
    /// Custom todos (guideId == nil) always default to Track 1 regardless of taskType.
    static func classify(todo: Todo) -> ReminderTrack {
        // Custom todos (no guide) → always Track 1
        if todo.guideId == nil {
            return .track1Individual
        }
        return classify(todo.taskType)
    }

    /// Check if a track promotion is allowed.
    ///
    /// Only Track 2 → Track 1 promotion is permitted (safety direction).
    /// Track 1 → Track 2 demotion is architecturally blocked.
    static func canPromote(from: ReminderTrack, to: ReminderTrack) -> Bool {
        from == .track2Briefing && to == .track1Individual
    }
}
