import Foundation

/// The one place the "no past schedules" rule (SR-074) is decided: a shift may write only rows that end
/// today or later. A planner refusal carries the message the sheet shows.
enum ShiftFeasibility: Equatable {
    case applicable
    case refusedPastWindow
    case unavailable(String)

    static func evaluate(_ rows: [Todo], today: String) -> Self {
        rows.allSatisfy { $0.windowEnd >= today } ? .applicable : .refusedPastWindow
    }
}
