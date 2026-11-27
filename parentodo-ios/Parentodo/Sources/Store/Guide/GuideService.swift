import Foundation

enum GuideAvailability {
    case parked
    case offered
}

/// A family's Guide subscription with its bundled Guide; `guide` is nil when the bundle no longer has it.
struct GuideSubscriptionSummary: Identifiable {
    let record: GuideRecord
    let guide: Guide?

    var id: String {
        record.id
    }

    var hasPendingUpgrade: Bool {
        record.pendingUpgradeTo != nil
    }
}

enum GuideNotice: Equatable {
    case upgrade(String)
    case ended(GuideEndedNotice)
}

enum GuideAddResult: Equatable {
    /// `createdCount` counts the items that had not ended when the add was sent.
    case added(createdCount: Int)
    /// No family, Guide, child or anchor yet, so nothing was sent.
    case notReady
}

struct GuideOnboardingAdd {
    let guide: Guide
    let memberId: String
    let anchorDate: Date
}

/// The only way into Guides for screens: add, preview, list, remove and upgrade.
/// It holds no state; every read goes to the store, with the store's clock and calendar.
@MainActor
final class GuideService {
    private let store: FamilyDataStore

    fileprivate init(store: FamilyDataStore) {
        self.store = store
    }

    // MARK: - Adding a Guide

    func eligibleChildren(guideId: String) -> [FamilyMemberInfo] {
        let subscribedIds = Set(
            store.activeGuides
                .filter { $0.sourceGuideId == guideId }
                .flatMap(\.guideSubscriptions)
                .filter(\.isActive)
                .compactMap(\.subjectMemberId)
        )
        return store.childMembers.filter { !subscribedIds.contains($0.id) }
    }

    /// `pickedBirthDate` is the date typed for a child with no birth date, or nil while it is not confirmed.
    func preview(guideId: String, childId: String, entryYearAdjust: Int, pickedBirthDate: Date?) -> GuidePreview? {
        guard let guide = bundledGuide(id: guideId),
              let child = store.childMembers.first(where: { $0.id == childId }) else { return nil }
        let now = store.clock()
        let birthDate = child.birthDate ?? pickedBirthDate
        let entryYear = birthDate.flatMap {
            guide.schoolEntryYear(birthDate: $0, adjust: entryYearAdjust, calendar: store.calendar())
        }
        let anchorDate = birthDate.map {
            ScheduleResolver.resolveAnchorDate(
                anchorType: guide.anchorType,
                birthDate: $0,
                isBorn: child.isBorn,
                schoolSystem: guide.schoolSystem,
                schoolEntryYearOverride: entryYear
            )
        }
        // SR-029: the same clock createFromGuide filters with, so the marker matches what is saved.
        let today = now.isoDateString
        let items: [ResolvedGuideEntry] = anchorDate.map { anchor in
            guide.orderedItems.map { item -> ResolvedGuideEntry in
                let window = ScheduleResolver.resolve(anchor: anchor, rule: item.scheduleRule)
                let isPast = GuideCreationItems.hasEnded(window, today: today)
                return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
            }
        } ?? []
        return GuidePreview(
            anchorDate: anchorDate,
            entryYear: entryYear,
            items: items,
            latestBirthDate: now
        )
    }

    func select(_ child: FamilyMemberInfo, in selection: inout GuideChildSelectionState) {
        selection.select(child, latestBirthDate: store.clock())
    }

    func preview(guideId: String, selection: GuideChildSelectionState) -> GuidePreview? {
        guard let child = selection.selectedChild else { return nil }
        return preview(
            guideId: guideId, childId: child.id, entryYearAdjust: selection.entryYearAdjust,
            pickedBirthDate: selection.pickedBirthDate
        )
    }

    func add(guideId: String, selection: GuideChildSelectionState) async throws -> GuideAddResult {
        guard let child = selection.selectedChild else { return .notReady }
        return try await add(
            guideId: guideId, childId: child.id, entryYearAdjust: selection.entryYearAdjust,
            pickedBirthDate: selection.pickedBirthDate
        )
    }

    func add(
        guideId: String, childId: String, entryYearAdjust: Int, pickedBirthDate: Date?
    ) async throws -> GuideAddResult {
        guard store.familyId != nil,
              let guide = bundledGuide(id: guideId),
              let preview = self.preview(
                  guideId: guideId, childId: childId, entryYearAdjust: entryYearAdjust, pickedBirthDate: pickedBirthDate
              ),
              let anchorDate = preview.anchorDate else { return .notReady }
        let createdCount = preview.remainingCount
        try await store.createFromGuide(guide: guide, memberId: childId, anchorDate: anchorDate)
        return .added(createdCount: createdCount)
    }

    // MARK: - Onboarding

    /// The bundled Guides onboarding offers for the entered children: all of them before any child is entered.
    func catalog(for children: [Child], from guides: [Guide] = GuideLoader.loadAll()) -> [GuideCatalogEntry] {
        guard !children.isEmpty else {
            return guides.map { GuideCatalogEntry(guide: $0, matchingChildCount: nil) }
        }
        return guides.compactMap { guide in
            let count = children.count { guide.isApplicable(to: $0) }
            return count > 0 ? GuideCatalogEntry(guide: guide, matchingChildCount: count) : nil
        }
    }

    /// Each selected Guide for each new child it applies to, Guide by Guide. `childInputs` and `childMemberIds`
    /// are in `children` order; a child past the end of either is skipped.
    func onboardingAdds(
        _ guideIds: Set<String>, children: [Child], childInputs: [ChildInput], childMemberIds: [String],
        from guides: [Guide] = GuideLoader.loadAll()
    ) -> [GuideOnboardingAdd] {
        guides.filter { guideIds.contains($0.id) }.flatMap { guide in
            children.indices.compactMap { index -> GuideOnboardingAdd? in
                guard index < childInputs.count, index < childMemberIds.count,
                      guide.isApplicable(to: children[index]) else { return nil }
                let input = childInputs[index]
                let anchorDate = ScheduleResolver.resolveAnchorDate(
                    anchorType: guide.anchorType,
                    birthDate: input.birthDate,
                    isBorn: input.isBorn,
                    schoolSystem: guide.schoolSystem
                )
                return GuideOnboardingAdd(guide: guide, memberId: childMemberIds[index], anchorDate: anchorDate)
            }
        }
    }

    /// Sends `onboardingAdds` in order and stops at the first failure.
    func addForOnboarding(
        _ guideIds: Set<String>, children: [Child], childInputs: [ChildInput], childMemberIds: [String],
        from guides: [Guide] = GuideLoader.loadAll()
    ) async throws {
        for add in onboardingAdds(
            guideIds, children: children, childInputs: childInputs, childMemberIds: childMemberIds, from: guides
        ) {
            try await store.createFromGuide(guide: add.guide, memberId: add.memberId, anchorDate: add.anchorDate)
        }
    }

    // MARK: - Subscriptions

    /// Subscriptions whose Guide is still bundled, unsubscribed ones included: the Guides a new Todo can join.
    var subscribed: [GuideSubscriptionSummary] {
        store.activeGuides.compactMap { record in
            bundledGuide(id: record.sourceGuideId).map { GuideSubscriptionSummary(record: record, guide: $0) }
        }
    }

    /// Subscriptions not unsubscribed, including ones whose Guide is no longer bundled: the Guides Settings lists.
    var managed: [GuideSubscriptionSummary] {
        store.activeGuides.filter { $0.unsubscribedAt == nil }.map { record in
            GuideSubscriptionSummary(record: record, guide: bundledGuide(id: record.sourceGuideId))
        }
    }

    /// Every member a subscription of this record covers, unsubscribed subscriptions included.
    func coveredMemberIds(of record: GuideRecord) -> Set<String> {
        Set(record.guideSubscriptions.compactMap(\.subjectMemberId))
    }

    /// `guideId` is the GuideRecord id, which is what Todo.guideId holds.
    func latestActiveWindowEnd(guideId: String) -> String? {
        store.todos
            .filter { $0.guideId == guideId && $0.status.isActive }
            .map(\.windowEnd)
            .max()
    }

    func unsubscribe(_ record: GuideRecord) async throws {
        try await store.unsubscribeGuide(record)
    }

    func approveUpgrade(_ record: GuideRecord) async throws {
        try await store.approveGuideUpgrade(record)
    }

    // MARK: - Notices

    var notice: GuideNotice? {
        if let upgrade = store.guideUpgradeNotice { return .upgrade(upgrade) }
        return store.guideEndedNotice.map(GuideNotice.ended)
    }

    func dismiss(_ notice: GuideNotice) {
        switch notice {
        case .upgrade: store.dismissGuideUpgradeNotice()
        case .ended: store.dismissGuideEndedNotice()
        }
    }

    private func bundledGuide(id: String) -> Guide? {
        store.availableGuides.first { $0.id == id }
    }
}

extension FamilyDataStore {
    /// nil when Guides are parked. Always offered until the switch lands; callers already handle nil.
    var guides: GuideService? {
        GuideService(store: self)
    }
}
