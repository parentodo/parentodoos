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
}
