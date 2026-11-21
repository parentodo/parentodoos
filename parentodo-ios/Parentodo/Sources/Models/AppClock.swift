import Foundation

/// The one way code reads "now" and the device calendar. Take an `AppClock` from the
/// caller instead of reading `Date()` or `Calendar.current`, so a test can pin today and
/// the calendar. Only App/ creates `AppClock.device`; Views read `@Environment(\.appClock)`.
struct AppClock: Sendable {
    let now: @Sendable () -> Date
    let calendar: @Sendable () -> Calendar
}
