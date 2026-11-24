import Foundation

extension FamilyDataStore {
    func scheduleAnchorDates(for todos: [Todo]) -> [String: Date] {
        anchorDates(for: todos, resolve: GuideAnchorResolution.civilNoonAnchor)
    }

    /// SR-095: the anchor each Todo's restore recomputes from. No entry keeps the stored window.
    func restoreAnchorDates(for todos: [Todo]) -> [String: Date] {
        anchorDates(for: todos, resolve: GuideAnchorResolution.restoreAnchor)
    }

    private func anchorDates(
        for todos: [Todo],
        resolve: (AnchorKind, String?, GuideSubscription?) -> Date?
    ) -> [String: Date] {
        let subscriptions = Dictionary(
            activeGuides.flatMap(\.guideSubscriptions).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var result: [String: Date] = [:]
        for todo in todos {
            guard let ref = todo.anchorRef,
                  let date = resolve(
                    ref.kind,
                    members.first(where: { $0.id == ref.ownerMemberId })?.birthCivilDate,
                    todo.subscriptionId.flatMap { subscriptions[$0] }
                  ) else { continue }
            result[todo.id] = date
        }
        return result
    }

    /// ADR 0002: a Guide Todo whose anchor is not known yet shifts from its stored window. Only a subscription the
    /// anchor backfill could not reconcile is held back. Mirrors functions/src/lifecycle-shift.js anchorConflictTodoIds.
    func anchorConflictTodoIds(in todos: [Todo]) -> [String] {
        Self.anchorConflictTodoIds(in: todos, subscriptions: activeGuides.flatMap(\.guideSubscriptions))
    }

    nonisolated static func anchorConflictTodoIds(in todos: [Todo], subscriptions: [GuideSubscription]) -> [String] {
        let conflicted = Set(subscriptions.filter { $0.anchorBackfill == .conflict }.map(\.id))
        return todos.filter { $0.subscriptionId.map(conflicted.contains) == true }.map(\.id)
    }
}
