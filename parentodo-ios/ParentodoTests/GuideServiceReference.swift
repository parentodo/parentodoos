import Foundation
@testable import Parentodo

/// Copies of the Guide logic that Views and ViewModels held at dev/build 8756773e, before GuideService.
/// Where the old code read Calendar.current or Date.now, the copy takes a parameter, so a comparison can
/// feed it the store's calendar and clock and test the move apart from the calendar change.
enum GuideLogicReference {
    /// The GuideDetailView state its Guide logic read.
    struct DetailState {
        let guide: Guide
        let selectedChild: FamilyMemberInfo?
        let showDatePicker: Bool
        let pickedDate: Date
        let entryYearAdjust: Int
    }

    struct OnboardingAdd: Equatable {
        let guideId: String
        let memberId: String
        let anchorDate: Date
    }

    struct SettingRow: Equatable {
        let recordId: String
        let guideId: String?
        let hasPendingUpgrade: Bool
    }

    struct NewEditGuideItem: Equatable {
        let recordId: String
        let title: String
        let icon: String
    }

    // MARK: GuideDetailView.swift:44-98

    static func availableChildren(
        guide: Guide, activeGuides: [GuideRecord], childMembers: [FamilyMemberInfo]
    ) -> [FamilyMemberInfo] {
        let takenIds = Set(
            activeGuides
                .filter { $0.sourceGuideId == guide.id }
                .flatMap(\.guideSubscriptions)
                .filter(\.isActive)
                .compactMap(\.subjectMemberId)
        )
        return childMembers.filter { !takenIds.contains($0.id) }
    }

    static func adjustedEntryYear(_ state: DetailState, deviceCalendar: Calendar) -> Int? {
        let isSchoolGuide = state.guide.anchorType == .schoolEntryDate
        let birthDate = state.selectedChild?.birthDate ?? (state.showDatePicker ? nil : state.pickedDate)
        guard isSchoolGuide, let birthDate else { return nil }
        let birthYear = Calendar.gregorian(matching: deviceCalendar).component(.year, from: birthDate)
        let offset = state.guide.schoolSystem?.birthYearOffset ?? 6
        return birthYear + offset + state.entryYearAdjust
    }

    static func resolvedAnchorDate(_ state: DetailState, deviceCalendar: Calendar) -> Date? {
        guard let child = state.selectedChild else { return nil }
        let birthDate = child.birthDate ?? state.pickedDate
        guard child.birthDate != nil || !state.showDatePicker else { return nil }
        let isSchoolGuide = state.guide.anchorType == .schoolEntryDate
        return ScheduleResolver.resolveAnchorDate(
            anchorType: state.guide.anchorType,
            birthDate: birthDate,
            isBorn: child.isBorn,
            schoolSystem: state.guide.schoolSystem,
            schoolEntryYearOverride: isSchoolGuide ? adjustedEntryYear(state, deviceCalendar: deviceCalendar) : nil
        )
    }

    static func resolvedItems(_ state: DetailState, deviceCalendar: Calendar, now: Date) -> [ResolvedGuideEntry] {
        guard let anchorDate = resolvedAnchorDate(state, deviceCalendar: deviceCalendar) else { return [] }
        let today = now.isoDateString
        return state.guide.items.map { item in
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            let isPast = GuideCreationItems.hasEnded(window, today: today)
            return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
        }.sorted { $0.item.sortOrder < $1.item.sortOrder }
    }

    static func futureItemCount(_ state: DetailState, deviceCalendar: Calendar, now: Date) -> Int {
        resolvedItems(state, deviceCalendar: deviceCalendar, now: now).count { !$0.isPast }
    }

    // MARK: GuideAssignmentView.swift:18-30, GuideChildSelectionView.swift:103,137

    static func anchorIsReady(_ state: DetailState) -> Bool {
        guard let child = state.selectedChild else { return false }
        return child.birthDate != nil || !state.showDatePicker
    }

    static func isSaveEnabled(_ state: DetailState, isSaving: Bool, deviceCalendar: Calendar, now: Date) -> Bool {
        let hasUnendedItem = resolvedItems(state, deviceCalendar: deviceCalendar, now: now).contains { !$0.isPast }
        return state.selectedChild != nil && !isSaving && anchorIsReady(state) && hasUnendedItem
    }

    static func showsBirthDatePicker(_ state: DetailState) -> Bool {
        state.selectedChild != nil && state.selectedChild?.birthDate == nil
    }

    // MARK: OnboardingFlowViewModel.swift:196-231

    static func anchorTypeMatches(_ anchorType: AnchorType, isBorn: Bool) -> Bool {
        switch anchorType {
        case .dueDate:
            return !isBorn
        case .birthDate, .schoolEntryDate:
            return isBorn
        case .weddingDate:
            return false
        }
    }

    static func onboardingAdds(
        childMemberIds: [String], selectedGuideIds: Set<String>, children: [Child], childInputs: [ChildInput]
    ) -> [OnboardingAdd] {
        let allGuides = GuideLoader.loadAll()
        let selectedGuides = allGuides.filter { selectedGuideIds.contains($0.id) }
        var adds: [OnboardingAdd] = []
        for guide in selectedGuides {
            for (index, child) in children.enumerated() {
                guard index < childInputs.count,
                      index < childMemberIds.count else { continue }
                let input = childInputs[index]
                let memberId = childMemberIds[index]
                guard anchorTypeMatches(guide.anchorType, isBorn: child.isBorn) else { continue }
                let anchorDate = ScheduleResolver.resolveAnchorDate(
                    anchorType: guide.anchorType,
                    birthDate: input.birthDate,
                    isBorn: input.isBorn,
                    schoolSystem: guide.schoolSystem
                )
                adds.append(OnboardingAdd(guideId: guide.id, memberId: memberId, anchorDate: anchorDate))
            }
        }
        return adds
    }

    // MARK: GuideSelectionView (Views/Onboarding):11-18,150-163

    static func onboardingGuides(children: [Child]) -> [Guide] {
        let guides = GuideLoader.loadAll()
        guard !children.isEmpty else { return guides }
        return guides.filter { guide in
            children.contains { guide.isApplicable(to: $0) }
        }
    }

    /// nil where the screen showed the generic target text.
    static func targetCount(guide: Guide, children: [Child]) -> Int? {
        guard !children.isEmpty else { return nil }
        return children.filter { guide.isApplicable(to: $0) }.count
    }

    // MARK: SettingViewModel+GuidePresentation.swift:4-28, without the display strings

    static func settingRows(records: [GuideRecord], availableGuides: [Guide]) -> [SettingRow] {
        records.filter { $0.unsubscribedAt == nil }.map { record in
            let guide = availableGuides.first { $0.id == record.sourceGuideId }
            return SettingRow(recordId: record.id, guideId: guide?.id, hasPendingUpgrade: record.pendingUpgradeTo != nil)
        }
    }

    // MARK: NewEditViewModel+Presentation.swift:71-95, NewEditViewModel+SubjectSelection.swift:12-16

    static func guideDisplayItems(activeGuides: [GuideRecord], availableGuides: [Guide]) -> [NewEditGuideItem] {
        activeGuides.compactMap { record in
            guard let guide = availableGuides.first(where: { $0.id == record.sourceGuideId }) else { return nil }
            return NewEditGuideItem(recordId: record.id, title: guide.displayTitle, icon: guide.icon)
        }
    }

    static func monthChipsMaxEnd(selectedGuide: GuideRecord?, todos: [Todo]) -> String? {
        guard let guideId = selectedGuide?.id else { return nil }
        return todos
            .filter { $0.guideId == guideId && $0.status.isActive }
            .map(\.windowEnd)
            .max()
    }

    static func coveredMemberIds(for guide: GuideRecord, visible: Set<String>) -> Set<String> {
        Set(guide.guideSubscriptions.compactMap(\.subjectMemberId)).intersection(visible)
    }

    // MARK: HomeView+Alerts.swift:93-96

    static func guideNotice(upgradeNotice: String?, endedNotice: GuideEndedNotice?) -> GuideNotice? {
        if let notice = upgradeNotice { return .upgrade(notice) }
        return endedNotice.map(GuideNotice.ended)
    }
}

@MainActor
enum GuideServiceFixtures {
    static func store(now: Date, calendar: Calendar, todoRepo: MockTodoRepository = MockTodoRepository()) -> FamilyDataStore {
        let store = FamilyDataStore(
            todoRepo: todoRepo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository(),
            clock: { now },
            calendar: { calendar }
        )
        if let defaults = UserDefaults(suiteName: "GuideServiceTests-\(UUID().uuidString)") {
            store.guideEndedNotices = GuideEndedNoticeLog(defaults: defaults)
        }
        return store
    }

    static func calendar(_ identifier: Calendar.Identifier, timeZone: String) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .gmt
        return calendar
    }

    static func instant(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso) ?? .distantPast
    }

    static func child(_ id: String, isBorn: Bool = true, birthDate: Date?) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id, name: id, role: MemberRole.child.rawValue, gender: "Boy", isBorn: isBorn, birthDate: birthDate
        )
    }

    static func parent(userId: String) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: "parent-\(userId)", name: "Parent", role: MemberRole.parent.rawValue, gender: "female",
            isBorn: true, birthDate: nil, userId: userId
        )
    }

    static func guide(
        _ id: String, anchorType: AnchorType, schoolSystem: SchoolSystem? = nil, itemDays: [Int] = [-400, 30, 400]
    ) -> Guide {
        Guide(
            id: id,
            anchorType: anchorType,
            schoolSystem: schoolSystem,
            title: id,
            subtitle: id,
            icon: "checkmark",
            items: itemDays.enumerated().map { index, day in
                GuideItem(
                    id: "\(id)-\(index)",
                    title: "\(id) \(index)",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: day)),
                    sortOrder: itemDays.count - index,
                    taskType: nil
                )
            }
        )
    }

    static func record(
        _ id: String, guideId: String, unsubscribedAt: Date? = nil, pendingUpgradeTo: Int? = nil,
        subjects: [(memberId: String, active: Bool)] = []
    ) -> GuideRecord {
        GuideRecord(
            id: id,
            sourceGuideId: guideId,
            anchorType: .birthDate,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTo,
            subscriptions: subjects.map { subject in
                GuideSubscription(
                    id: "\(id)__\(subject.memberId)",
                    guideId: guideId,
                    subjectMemberId: subject.memberId,
                    anchorRef: nil,
                    guideVersion: 1,
                    startedAt: .distantPast,
                    unsubscribedAt: subject.active ? nil : .distantPast
                )
            }
        )
    }

    /// The onboarding catalog a render test passes to GuideSelectionView.
    static func catalog(for children: [Child]) -> [GuideCatalogEntry] {
        FamilyDataStore(todoRepo: MockTodoRepository(), familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
            .guides?.catalog(for: children) ?? []
    }
}
