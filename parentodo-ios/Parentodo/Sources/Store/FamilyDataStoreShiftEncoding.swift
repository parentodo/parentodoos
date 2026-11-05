import Foundation

extension FamilyDataStore {
    func encodeShiftIntent(_ intent: ShiftIntent) -> [String: Any] {
        switch intent {
        case .unchanged:
            return ["kind": "none"]
        case .relativeOffset(let offset):
            return [
                "kind": "relativeOffset",
                "offset": encodeDateComponents(offset)
            ]
        case .pinned(let windowStart, let windowEnd, let precision):
            return [
                "kind": "pinned",
                "window_start": windowStart,
                "window_end": windowEnd,
                "precision": precision.rawValue
            ]
        }
    }

    private func encodeDateComponents(_ components: DateComponents) -> [String: Any] {
        var data: [String: Any] = [:]
        if let year = components.year { data["year"] = year }
        if let month = components.month { data["month"] = month }
        if let weekOfYear = components.weekOfYear { data["week_of_year"] = weekOfYear }
        if let day = components.day { data["day"] = day }
        return data
    }
}
