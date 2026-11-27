import Foundation

/// One Guide item resolved against a child's anchor, as the assignment screen lists it.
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

/// What adding one Guide for one child would create.
struct GuidePreview {
    /// nil while the child has no birth date and none was confirmed.
    let anchorDate: Date?
    /// The Gregorian school entry year with the user's adjustment; nil unless the Guide anchors on school entry.
    let entryYear: Int?
    /// In Guide order (`sortOrder`).
    let items: [ResolvedGuideEntry]
    let needsBirthDate: Bool
    /// A typed birth date may not be later than this.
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

/// A Guide onboarding offers, with how many of the entered children it applies to;
/// `matchingChildCount` is nil when no child was entered yet.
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

    /// Gregorian birth year + the school system's offset (6 without one) + `adjust`;
    /// nil for a Guide that does not anchor on school entry.
    func schoolEntryYear(birthDate: Date, adjust: Int, calendar: Calendar) -> Int? {
        guard anchorType == .schoolEntryDate else { return nil }
        let birthYear = Calendar.gregorian(matching: calendar).component(.year, from: birthDate)
        return birthYear + (schoolSystem?.birthYearOffset ?? 6) + adjust
    }
}
