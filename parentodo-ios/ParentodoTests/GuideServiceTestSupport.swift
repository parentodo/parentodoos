import Foundation
@testable import Parentodo

/// Fixtures shared by the GuideService suites.
@MainActor
enum GuideServiceFixtures {
    static let parentUserID = "user-1"

    static var now: Date {
        instant(year: 2026, month: 6, day: 15, hour: 12, timeZone: .current)
    }

    static func makeStore(
        repo: MockTodoRepository = MockTodoRepository(),
        members: [FamilyMemberInfo],
        guides: [Guide] = [],
        activeGuides: [GuideRecord] = [],
        calendar: @escaping () -> Calendar = { .current },
        familyId: String? = nil,
        userId: String? = nil,
        now: Date = GuideServiceFixtures.now
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo, clock: { now }, calendar: calendar)
        store.members = members
        store.availableGuides = guides
        store.activeGuides = activeGuides
        store.familyId = familyId
        store.currentUserId = userId
        return store
    }

    static func parent() -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: "parent-1", name: "Parent", role: MemberRole.parent.rawValue,
            gender: "female", isBorn: true, birthDate: nil, userId: parentUserID
        )
    }

    static func child(_ id: String, birthDate: Date?, isBorn: Bool = true) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id, name: id, role: MemberRole.child.rawValue,
            gender: "Boy", isBorn: isBorn, birthDate: birthDate
        )
    }

    static func guide(
        id: String = "guide-1",
        anchorType: AnchorType = .birthDate,
        schoolSystem: SchoolSystem? = nil,
        items: [GuideItem]? = nil
    ) -> Guide {
        Guide(
            id: id,
            anchorType: anchorType,
            schoolSystem: schoolSystem,
            title: "Guide \(id)",
            subtitle: "Guide subtitle",
            icon: "calendar",
            items: items ?? [
                item(id: "ended", startDay: -10, lengthDays: 3, sortOrder: 1),
                item(id: "upcoming", startDay: 3, lengthDays: 1, sortOrder: 2),
            ]
        )
    }

    static func item(id: String, startDay: Int, lengthDays: Int, sortOrder: Int) -> GuideItem {
        GuideItem(
            id: id,
            title: "Item \(id)",
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: startDay),
                windowDuration: .components(DateComponents(day: lengthDays))
            ),
            sortOrder: sortOrder,
            taskType: nil
        )
    }

    static func record(
        id: String,
        sourceGuideId: String,
        memberIds: [String],
        unsubscribedAt: Date? = nil,
        pendingUpgradeTo: Int? = nil
    ) -> GuideRecord {
        GuideRecord(
            id: id,
            sourceGuideId: sourceGuideId,
            anchorType: .birthDate,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTo,
            subscriptions: memberIds.map { memberId in
                GuideSubscription(
                    id: "\(id):\(memberId)",
                    guideId: sourceGuideId,
                    subjectMemberId: memberId,
                    anchorRef: AnchorRef(ownerMemberId: memberId, kind: .birthDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 0),
                    unsubscribedAt: unsubscribedAt
                )
            }
        )
    }

    static func todo(id: String, guideId: String, windowEnd: String, status: TodoStatus) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            title: "Todo \(id)",
            subjectKindOverride: .family,
            subjectMemberIdOverride: nil,
            sortOrder: 1,
            windowStart: windowEnd,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    static func calendar(in identifier: String) -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: identifier) ?? .current
        return value
    }

    static func instant(year: Int, month: Int, day: Int, hour: Int, timeZone: TimeZone) -> Date {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = timeZone
        return value.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
    }
}
