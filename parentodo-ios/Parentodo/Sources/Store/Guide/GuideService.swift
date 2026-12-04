import Foundation

/// Whether v1 offers Guides at all. One required decision at the session seam; the engine never reads it.
enum GuideAvailability {
    case parked
    case offered
}

/// The one Guide entry point. Views, App Commands and App Intents call this; the engine
/// (shift, restore, anchors, sync, titles) never does. Each read builds a service from the
/// store, so the service holds no state of its own.
@MainActor
final class GuideService {
    let store: FamilyDataStore

    fileprivate init(store: FamilyDataStore) {
        self.store = store
    }

    // MARK: - Catalog

    var catalog: [Guide] {
        store.availableGuides
    }

    /// The catalog a set of onboarding drafts can use: a Guide applies when at least one child matches it.
    func catalog(for children: [Child]) -> [Guide] {
        guard !children.isEmpty else { return catalog }
        return catalog.filter { guide in
            children.contains { guide.isApplicable(to: $0) }
        }
    }

    // MARK: - Children

    /// how many of these drafts this Guide applies to.
    func applicableChildCount(guideId: String, children: [Child]) -> Int {
        guard let guide = store.availableGuides.first(where: { $0.id == guideId }) else { return 0 }
        return children.count { guide.isApplicable(to: $0) }
    }

    /// The active children this Guide has not been assigned to yet.
    func eligibleChildren(guideId: String) -> [FamilyMemberInfo] {
        let assignedIds = Set(
            store.activeGuides
                .filter { $0.sourceGuideId == guideId }
                .flatMap(\.guideSubscriptions)
                .filter(\.isActive)
                .compactMap(\.subjectMemberId)
        )
        return store.childMembers.filter { !assignedIds.contains($0.id) }
    }

    /// the child card's date text, in the injected calendar rather than the device one.
    func birthDateText(_ date: Date) -> String {
        GuideDateText.birthDate(date, calendar: store.calendar())
    }

    // MARK: - Preview

    /// The assignment screen's numbers. `pickedBirthDate` is nil while a child's picker is open,
    /// which is exactly when the anchor is not ready.
    func preview(
        guideId: String,
        childId: String,
        entryYearAdjust: Int,
        pickedBirthDate: Date?
    ) -> GuidePreview? {
        guard let guide = store.availableGuides.first(where: { $0.id == guideId }),
              let child = store.members.first(where: { $0.id == childId }) else { return nil }
        let resolved = resolve(
            guide: guide,
            child: child,
            entryYearAdjust: entryYearAdjust,
            pickedBirthDate: pickedBirthDate
        )
        let items = resolved.anchorDate.map { self.items(for: guide, anchor: $0) } ?? []
        return GuidePreview(
            isSchoolGuide: guide.anchorType == .schoolEntryDate,
            anchorIsReady: resolved.anchorDate != nil,
            anchorDate: resolved.anchorDate,
            entryYearDisplay: entryYearDisplay(guide: guide, entryYear: resolved.entryYear),
            entryYearAdjustmentDisplay: entryYearAdjustmentDisplay(entryYearAdjust),
            items: items,
            futureItemCount: items.count { !$0.isPast }
        )
    }

    // MARK: - Add

    /// Adds one Guide to each member whose anchor this call can resolve.
    func add(
        guideId: String,
        for memberIds: [String],
        entryYearAdjust: Int,
        pickedBirthDate: Date?
    ) async throws -> [GuideAddResult] {
        guard let guide = store.availableGuides.first(where: { $0.id == guideId }) else { return [] }
        var results: [GuideAddResult] = []
        for memberId in memberIds {
            guard let child = store.members.first(where: { $0.id == memberId }) else { continue }
            let resolved = resolve(
                guide: guide,
                child: child,
                entryYearAdjust: entryYearAdjust,
                pickedBirthDate: pickedBirthDate
            )
            guard let anchor = resolved.anchorDate else { continue }
            try await store.createFromGuide(guide: guide, memberId: memberId, anchorDate: anchor)
            let createdCount = GuideCreationItems.unended(
                guide,
                anchorDate: anchor,
                today: todayCivilDate,
                timeZone: store.calendar().timeZone
            ).items.count
            results.append(GuideAddResult(createdCount: createdCount))
        }
        return results
    }

    /// Today in the injected calendar, the same day `FamilyDataStore.createFromGuide` filters
    /// with, so the preview's count and the saved count agree.
    var todayCivilDate: String {
        store.clock().isoDateString(in: store.calendar().timeZone)
    }

    /// The latest birth date the assignment picker may offer, and the validation bound.
    var latestBirthDate: Date {
        store.clock()
    }

    // MARK: - Private

    private struct ResolvedAnchor {
        let anchorDate: Date?
        let entryYear: Int?
    }

    private func resolve(
        guide: Guide,
        child: FamilyMemberInfo,
        entryYearAdjust: Int,
        pickedBirthDate: Date?
    ) -> ResolvedAnchor {
        let birthDate: Date?
        if let stored = child.birthDate {
            birthDate = stored
        } else if let picked = pickedBirthDate, picked <= store.clock() {
            birthDate = picked
        } else {
            birthDate = nil
        }
        let entryYear = birthDate.flatMap {
            GuideAnchor.schoolEntryYear(
                birthDate: $0,
                guide: guide,
                adjustment: entryYearAdjust,
                calendar: store.calendar()
            )
        }
        guard let birthDate else { return ResolvedAnchor(anchorDate: nil, entryYear: entryYear) }
        let anchorDate = ScheduleResolver.resolveAnchorDate(
            anchorType: guide.anchorType,
            birthDate: birthDate,
            isBorn: child.isBorn,
            schoolSystem: guide.schoolSystem,
            schoolEntryYearOverride: guide.anchorType == .schoolEntryDate ? entryYear : nil
        )
        return ResolvedAnchor(anchorDate: anchorDate, entryYear: entryYear)
    }

    private func items(for guide: Guide, anchor: Date) -> [ResolvedGuideEntry] {
        let timeZone = store.calendar().timeZone
        return guide.items.map { item in
            let window = ScheduleResolver.resolve(anchor: anchor, rule: item.scheduleRule, timeZone: timeZone)
            let isPast = GuideCreationItems.hasEnded(window, today: todayCivilDate)
            return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
        }.sorted { $0.item.sortOrder < $1.item.sortOrder }
    }

    private func entryYearDisplay(guide: Guide, entryYear: Int?) -> String? {
        guard let entryYear else { return nil }
        let monthName = Calendar.gregorian(matching: store.calendar())
            .gregorianMonthName(guide.schoolSystem?.entryMonth ?? 9)
        return String(
            format: AppStrings.guides("content.assignment.entry_year.value", defaultValue: "%2$@ %1$d"),
            entryYear,
            monthName
        )
    }

    private func entryYearAdjustmentDisplay(_ adjustment: Int) -> String {
        let signed = adjustment > 0 ? "+\(adjustment)" : "\(adjustment)"
        return String(
            format: AppStrings.guides(
                "content.assignment.entry_year.adjusted",
                defaultValue: "Adjusted %@ years from automatic calculation"
            ),
            signed
        )
    }
}

extension FamilyDataStore {
    /// nil while parked. The same file owns the fileprivate init, so nothing else can build a service.
    var guides: GuideService? {
        guideAvailability == .offered ? GuideService(store: self) : nil
    }
}
