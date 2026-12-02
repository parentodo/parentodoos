import Foundation

/// The Guide surfaces' date text, in a Gregorian calendar built from the caller's device calendar.
enum GuideDateText {
    static func birthDate(_ date: Date, calendar: Calendar) -> String {
        let gregorian = Calendar.gregorian(matching: calendar)
        let year = gregorian.component(.year, from: date)
        let month = gregorian.component(.month, from: date)
        let day = gregorian.component(.day, from: date)
        return "\(year).\(month).\(day)"
    }
}

/// A child registered by onboarding, with the values one Guide add needs.
struct RegisteredChild: Sendable {
    let memberId: String
    let birthDate: Date
    let isBorn: Bool
}

/// What one Guide add created.
struct GuideAddResult: Equatable, Sendable {
    let createdCount: Int
}

/// One Guide item resolved against an anchor, for the assignment preview.
struct ResolvedGuideEntry: Identifiable {
    let item: GuideItem
    let window: ResolvedWindow
    let isPast: Bool

    var id: String { item.id }
}

/// The assignment screen's save state. A failure message outranks the saved count.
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

/// Everything the assignment screen shows, computed behind `GuideService.preview`.
struct GuidePreview {
    let isSchoolGuide: Bool
    /// False while a child with no birth date still has its picker open.
    let anchorIsReady: Bool
    let anchorDate: Date?
    let entryYearDisplay: String?
    let entryYearAdjustmentDisplay: String
    let items: [ResolvedGuideEntry]
    let futureItemCount: Int

    /// The service's half of the save gate: the anchor is ready and a fresh item remains.
    var canSave: Bool { anchorIsReady && futureItemCount > 0 }
}

/// The Guide notice Home shows. An upgrade notice outranks an add that created nothing.
enum GuideNotice: Equatable {
    case upgrade(String)
    case addedNothing(GuideEndedNotice)
}

/// One Settings row for a Guide the family subscribes to.
struct GuidePresentationRow: Identifiable {
    let id: String
    let icon: String
    let title: String
    let subjectSummary: String
    let hasPendingUpgrade: Bool
}

/// One Guide the family subscribes to, as the New Edit chip list reads it.
struct GuideSubscriptionSummary: Identifiable, Sendable {
    let id: String
    /// The bundle Guide id, not the Guide document id the Todos store.
    let guideId: String
    /// nil when the bundled catalog has no Guide for this record.
    let title: String?
    let icon: String?
    let subjectMemberIds: [String]
    let isUnsubscribed: Bool
    let pendingUpgradeTo: Int?
}
