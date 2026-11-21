import SwiftUI

// The clock seam: the only file allowed to read the device clock and calendar
// (ArchitectureRules NO_RAW_NOW and NO_AMBIENT_CALENDAR exempt it).
extension AppClock {
    /// Reads the device each call, so a time zone or calendar change takes effect at once.
    static let device = AppClock(now: { Date() }, calendar: { Calendar.current })
}

extension EnvironmentValues {
    @Entry var appClock: AppClock = .device
}
