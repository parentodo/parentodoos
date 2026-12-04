import Foundation

extension FamilyDataStore {
    /// N8: the actual completion date as the civil "YYYY-MM-DD" the Todo stores.
    func completionCivilDate(for date: Date) -> String {
        date.isoDateString(in: calendar().timeZone)
    }

    /// N8: the completion date picker may not go past now.
    func completionDateCeiling() -> Date {
        clock()
    }
}
