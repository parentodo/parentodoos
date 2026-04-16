import Foundation

/// Classifies todos into Track 1 (Individual Reminder) or Track 2 (Briefing)
/// based on their task type.
///
/// Known task types → Track 1 or Track 2 by type.
/// Unknown/nil/custom todos → Track 2 (briefing) for natural grouping.
/// Track 1→Track 2 demotion is architecturally blocked for known types.
enum TrackClassifier {

    /// Classify a todo's reminder track from its task type.
    ///
    /// - Parameter taskType: The task type from the guide bundle, or nil for custom/legacy todos.
    /// - Returns: The assigned reminder track.
    static func classify(_ taskType: TaskType?) -> ReminderTrack {
        guard let taskType else {
            // Custom/unknown todos → Track 2 briefing (natural grouping)
            return .track2Briefing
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
    /// Custom todos (guideId == nil) route to Track 2 (briefing) for natural grouping.
    static func classify(todo: Todo) -> ReminderTrack {
        // Custom todos (no guide) → Track 2 briefing (natural grouping)
        if todo.guideId == nil {
            return .track2Briefing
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
