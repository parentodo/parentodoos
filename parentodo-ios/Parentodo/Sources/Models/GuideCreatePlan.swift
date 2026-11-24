import Foundation

/// The subscription a Guide create meets on the server, reduced to what the plan reads.
struct GuideSubscriptionSnapshot: Equatable, Sendable {
    let anchor: GuideAnchor?
    let isUnsubscribed: Bool
}

enum GuideCreateRefusal: String, Codable, Equatable, Sendable {
    case anchorMismatch = "anchor_mismatch"
    case dateOutOfRange = "date_out_of_range"
}

/// What one Guide create writes. Todo ids are in payload order and name only Todos that do not exist yet.
enum GuideCreateDecision: Equatable, Sendable {
    case createSubscription(todoIds: [String])
    case reactivate(todoIds: [String])
    case writeMissing(todoIds: [String])
    /// Every item ended before `today`: nothing is written, not even the subscription (S-6).
    case allEnded
    case refuse(GuideCreateRefusal)
}

/// M-GUIDE GS1: the one place that decides which Todos a Guide create writes.
/// GR-10: an anchor or window outside 1900-2100 refuses the whole create.
/// GR-05: a subscription whose stored anchor differs in kind or date refuses it.
/// GR-03 (Q-11): an item whose window ended before `today` is not created; one ending today is.
/// GR-11, GR-12: an existing Todo is never written again, so planning the same create twice adds nothing.
enum GuideCreatePlan {
    static let earliestCivilDate = "1900-01-01"
    static let latestCivilDate = "2100-12-31"

    static func plan(
        existing: GuideSubscriptionSnapshot?,
        existingTodoIds: Set<String>,
        payload: TodoGuideCreatePayload,
        today: String
    ) -> GuideCreateDecision {
        guard isInSupportedRange(payload) else { return .refuse(.dateOutOfRange) }
        if let stored = existing?.anchor, let requested = payload.anchor,
           stored.kind != requested.kind || stored.date != requested.date {
            return .refuse(.anchorMismatch)
        }
        let openIds = GuideCreationItems.unended(payload.todoCreates, today: today).map(\.id)
        guard !openIds.isEmpty else { return .allEnded }
        let missingIds = openIds.filter { !existingTodoIds.contains($0) }
        guard let existing else { return .createSubscription(todoIds: missingIds) }
        return existing.isUnsubscribed ? .reactivate(todoIds: missingIds) : .writeMissing(todoIds: missingIds)
    }

    private static func isInSupportedRange(_ payload: TodoGuideCreatePayload) -> Bool {
        let anchorDate = payload.anchor?.date ?? payload.anchorDate.isoDateString
        let dates = [anchorDate] + payload.todoCreates.flatMap { [$0.windowStart, $0.windowEnd] }
        return dates.allSatisfy { (earliestCivilDate...latestCivilDate).contains($0) }
    }
}
