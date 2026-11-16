import Foundation

// MARK: - Habit Streak (AC23)

/// Tracks consecutive completion and miss counts for a daily recurring habit.
/// Codable for Firestore persistence.
struct HabitStreak: Codable, Sendable {

    // MARK: - Stored Fields

    let todoId: String
    private(set) var consecutiveDays: Int
    private(set) var consecutiveMisses: Int
    private(set) var lastCompletedDate: Date?
    private(set) var cooldownActive: Bool

    // MARK: - Constants

    /// Streak length after which the habit enters cooldown (every-other-day mode).
    static let cooldownThreshold = 21

    /// Number of consecutive misses before a recovery suggestion is offered.
    static let missRecoveryThreshold = 3

    // MARK: - Init

    init(
        todoId: String,
        consecutiveDays: Int = 0,
        consecutiveMisses: Int = 0,
        lastCompletedDate: Date? = nil,
        cooldownActive: Bool = false
    ) {
        self.todoId = todoId
        self.consecutiveDays = consecutiveDays
        self.consecutiveMisses = consecutiveMisses
        self.lastCompletedDate = lastCompletedDate
        self.cooldownActive = cooldownActive
    }

    // MARK: - Mutation

    /// Record a successful completion on the given date.
    /// Increments consecutiveDays, resets consecutiveMisses.
    mutating func recordCompletion(on date: Date) {
        consecutiveDays += 1
        consecutiveMisses = 0
        lastCompletedDate = date
        cooldownActive = shouldCooldown
    }

    /// Record a missed day.
    /// Increments consecutiveMisses, resets consecutiveDays streak.
    mutating func recordMiss(on date: Date) {
        consecutiveMisses += 1
        consecutiveDays = 0
        cooldownActive = false
    }

    // MARK: - Computed Properties

    /// True when the streak has reached the cooldown threshold (21 days).
    /// Suggests every-other-day mode to prevent burnout.
    var shouldCooldown: Bool {
        consecutiveDays >= Self.cooldownThreshold
    }

    /// Returns a recovery suggestion string when 3+ consecutive misses have occurred.
    /// Returns nil when the streak is healthy.
    var missRecoverySuggestion: String? {
        guard consecutiveMisses >= Self.missRecoveryThreshold else { return nil }
        switch consecutiveMisses {
        case 3:
            return String(
                localized: "notification.habit_streak.recovery.three_misses",
                defaultValue: """
                    It's okay to have a rough patch. Try starting with just 2 minutes \
                    today — small steps rebuild the habit.
                    """,
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 4...6:
            return String(
                localized: "notification.habit_streak.recovery.few_misses",
                defaultValue: "Missing a few days is normal. Pick one small part of the habit and do just that today.",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        default:
            return String(
                localized: "notification.habit_streak.recovery.many_misses",
                defaultValue: """
                    Everyone takes breaks. When you're ready, start fresh — \
                    past streaks don't define future ones.
                    """,
                table: "Todos",
                bundle: NotificationText.bundle
            )
        }
    }
}
