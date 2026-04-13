import Foundation

/// Per-window briefing schedule configuration.
/// Codable for Firestore serialization.
struct BriefingWindowConfig: Codable, Equatable, Sendable {
    /// Hour component (24-hour clock, 0–23).
    var hour: Int
    /// Minute component (0–59).
    var minute: Int
    /// Day of week for weekly briefings (1 = Sunday … 7 = Saturday). Ignored for "today" window.
    var weekday: Int?
    /// Whether this briefing window is enabled.
    var enabled: Bool

    /// Clamp hour/minute to quiet hours (07:00–21:00).
    mutating func clampToQuietHours() {
        let clampedHour = max(7, min(21, hour))
        // If clamped to the boundary hour, ensure minute doesn't push past 21:00
        if clampedHour == 21 {
            minute = 0
        }
        hour = clampedHour
    }
}

/// Full briefing schedule configuration for all windows.
/// `static let systemDefault` is the out-of-the-box configuration.
struct BriefingConfig: Codable, Equatable, Sendable {
    /// Today's briefing — default 08:00 daily.
    var today: BriefingWindowConfig
    /// This-week briefing — default Monday 09:00.
    var thisWeek: BriefingWindowConfig
    /// Next-week briefing — default Friday 18:00.
    var nextWeek: BriefingWindowConfig
    /// Within-a-month briefing — default Sunday 20:00 (weekly preview of upcoming items).
    var withinAMonth: BriefingWindowConfig

    /// System default: Today 08:00, This Week Mon 09:00, Next Week Fri 18:00, Within Month Sun 20:00.
    static let systemDefault = BriefingConfig(
        today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: true),
        thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),  // Monday
        nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),  // Friday
        withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)  // Sunday
    )

    /// Returns the window config for the given BriefingWindow.
    func windowConfig(for window: BriefingWindow) -> BriefingWindowConfig {
        switch window {
        case .today: return today
        case .thisWeek: return thisWeek
        case .nextWeek: return nextWeek
        case .withinAMonth: return withinAMonth
        }
    }
}
