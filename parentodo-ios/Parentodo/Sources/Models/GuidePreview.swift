import Foundation

struct ResolvedGuideEntry {
    let item: GuideItem
    let window: ResolvedWindow
    let isPast: Bool
}

struct GuideSaveState {
    var failureMessage: String?
    var savedCount: Int?

    mutating func recordFailure(message: String) {
        failureMessage = message
    }

    mutating func clearFailure() {
        failureMessage = nil
    }

    mutating func recordSuccess(savedCount: Int) {
        failureMessage = nil
        self.savedCount = savedCount
    }
}

struct GuidePreview {
    /// nil while the child has no birth date and none was confirmed.
    let anchorDate: Date?
    /// Gregorian even when the store calendar is not; nil unless the Guide anchors on school entry.
    let entryYear: Int?
    let items: [ResolvedGuideEntry]
    let needsBirthDate: Bool
    let latestBirthDate: Date

    var isAnchorReady: Bool {
        anchorDate != nil
    }

    var remainingCount: Int {
        items.count { !$0.isPast }
    }

    /// SR-029: a Guide whose items have all ended adds nothing, so there is nothing to save.
    var canSave: Bool {
        isAnchorReady && remainingCount > 0
    }
}

/// `matchingChildCount` is nil before any child is entered, where the screen shows generic text.
struct GuideCatalogEntry: Identifiable {
    let guide: Guide
    let matchingChildCount: Int?

    var id: String {
        guide.id
    }
}

extension Guide {
    var orderedItems: [GuideItem] {
        items.sorted { $0.sortOrder < $1.sortOrder }
    }

    func schoolEntryYear(birthDate: Date, adjust: Int, calendar: Calendar) -> Int? {
        guard anchorType == .schoolEntryDate else { return nil }
        let birthYear = Calendar.gregorian(matching: calendar).component(.year, from: birthDate)
        return birthYear + (schoolSystem?.birthYearOffset ?? 6) + adjust
    }
}
