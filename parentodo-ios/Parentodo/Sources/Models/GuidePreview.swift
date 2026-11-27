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

/// The child picked on the Guide assignment sheet and what was entered for it. A child picked without a birth
/// date sends the picker's date only once the picker is confirmed.
struct GuideChildSelectionState {
    private(set) var selectedChild: FamilyMemberInfo?
    private(set) var showDatePicker: Bool
    var entryYearAdjust: Int
    private var pickedDate: Date?

    init(
        selectedChild: FamilyMemberInfo? = nil, showDatePicker: Bool = false, entryYearAdjust: Int = 0,
        pickedDate: Date? = nil
    ) {
        self.selectedChild = selectedChild
        self.showDatePicker = showDatePicker
        self.entryYearAdjust = entryYearAdjust
        self.pickedDate = pickedDate
    }

    /// The picker's date is fixed when it first opens, so the preview and the save share one anchor.
    mutating func select(_ child: FamilyMemberInfo, latestBirthDate: Date) {
        selectedChild = child
        entryYearAdjust = 0
        showDatePicker = child.birthDate == nil
        if showDatePicker, pickedDate == nil { pickedDate = latestBirthDate }
    }

    mutating func confirmBirthDate() {
        showDatePicker = false
    }

    var pickerDate: Date {
        get { pickedDate ?? .distantPast }
        set { pickedDate = newValue }
    }

    /// Reads the child as it was picked: if the stored child loses its birth date while the sheet is open,
    /// nothing is sent and the preview has no anchor.
    var showsBirthDatePicker: Bool {
        selectedChild != nil && selectedChild?.birthDate == nil
    }

    var pickedBirthDate: Date? {
        guard selectedChild?.birthDate == nil, !showDatePicker else { return nil }
        return pickedDate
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
