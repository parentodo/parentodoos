import Foundation

extension FamilyDataStore {
    func scheduleAnchorDates(for todos: [Todo]) -> [String: Date] {
        let subscriptions = Dictionary(
            activeGuides.flatMap(\.guideSubscriptions).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var result: [String: Date] = [:]
        for todo in todos {
            guard let ref = todo.anchorRef,
                  let date = GuideAnchorResolution.civilNoonAnchor(
                    kind: ref.kind,
                    birthCivilDate: members.first(where: { $0.id == ref.ownerMemberId })?.birthCivilDate,
                    subscription: todo.subscriptionId.flatMap { subscriptions[$0] }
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
