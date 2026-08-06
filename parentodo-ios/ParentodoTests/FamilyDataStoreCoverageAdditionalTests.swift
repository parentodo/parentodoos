import Foundation
import Testing
@testable import Parentodo

@Suite("FamilyDataStore additional coverage")
struct FamilyDataStoreCoverageAdditionalTests {
    @Test("member role flags and avatar styles cover parent and child branches")
    @MainActor func memberRoleFlagsAndAvatars() {
        let mom = makeMember(id: "mom", role: .parent, gender: "female")
        let dad = makeMember(id: "dad", role: .parent, gender: "male")
        let boy = makeMember(id: "boy", role: .child, gender: "Boy")
        let girl = makeMember(id: "girl", role: .child, gender: "Girl")
        let baby = makeMember(id: "baby", role: .child, gender: "unknown")
        let archived = makeMember(id: "archived", role: .child, archivedAt: Date())
        let deleted = makeMember(id: "deleted", role: .child, deletedAt: Date())

        #expect(mom.isParent)
        #expect(!mom.isChild)
        #expect(archived.isArchived)
        #expect(deleted.isDeleted)

        if case .mama = mom.avatarStyle {} else { Issue.record("expected mama") }
        if case .papa = dad.avatarStyle {} else { Issue.record("expected papa") }
        if case .toddlerBoy = boy.avatarStyle {} else { Issue.record("expected toddler boy") }
        if case .toddlerGirl = girl.avatarStyle {} else { Issue.record("expected toddler girl") }
        if case .baby = baby.avatarStyle {} else { Issue.record("expected baby") }
    }

    @Test("member collections exclude archived and deleted members")
    @MainActor func memberCollectionsExcludeInactiveMembers() {
        let store = FamilyDataStore()
        store.members = [
            makeMember(id: "parent-active", role: .parent),
            makeMember(id: "child-active", role: .child),
            makeMember(id: "child-archived", role: .child, archivedAt: Date()),
            makeMember(id: "parent-deleted", role: .parent, deletedAt: Date())
        ]

        #expect(store.parentMembers.map(\.id) == ["parent-active"])
        #expect(store.childMembers.map(\.id) == ["child-active"])
        #expect(store.subjectMembers.map(\.id) == ["parent-active", "child-active"])
        #expect(store.membersById["child-active"]?.name == "Child Active")
    }

    @Test("status period counters and ratios use filtered todos")
    @MainActor func statusPeriodCountersAndRatios() {
        let store = FamilyDataStore()
        let now = Date()
        let today = now.isoDateString
        let calendar = Calendar.current
        let monthInterval = calendar.dateInterval(of: .month, for: now)!
        let rollingWeekStart = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))!
        let monthEnd = calendar.date(byAdding: .day, value: -1, to: monthInterval.end)!
        let monthStartIsInRollingWeek = monthInterval.start >= rollingWeekStart && monthInterval.start <= now
        let pendingMonthDate = monthStartIsInRollingWeek ? monthEnd : monthInterval.start
        let currentYearPrefix = String(today.prefix(4))
        store.todos = [
            makeTodo(id: "done-week", windowStart: today, status: .done),
            makeTodo(id: "pending-month", windowStart: pendingMonthDate.isoDateString, status: .pending),
            makeTodo(id: "pending-year", windowStart: "\(currentYearPrefix)-01-01", status: .pending),
            makeTodo(id: "archived", windowStart: today, status: .archived),
            makeTodo(id: "old", windowStart: "2000-01-01", status: .pending)
        ]

        #expect(store.totalCount == 4)
        #expect(store.completedCount == 1)
        #expect(store.deletedCount == 1)
        #expect(store.completionRatio == 0.25)
        #expect(store.completionPercentage == 25)
        #expect(store.completedCount(for: .all) == 1)
        #expect(store.deletedCount(for: .all) == 1)
        #expect(store.totalCount(for: .all) == 4)
        #expect(store.totalCount(for: .thisYear) == 3)
        #expect(store.totalCount(for: .thisMonth) == 2)
        #expect(store.totalCount(for: .thisWeek) == 1)
        #expect(store.completedCount(for: .thisWeek) == 1)
        #expect(store.deletedCount(for: .thisWeek) == 1)
        #expect(store.completionRatio(for: .thisWeek) == 1.0)
        #expect(store.completionPercentage(for: .thisWeek) == 100)
        #expect(store.completionPercentage(for: .all) == 25)
    }

    @Test("member stats resolve member, family, undetermined, and fallback labels")
    @MainActor func memberStatsAndSubjectDisplayNames() {
        let store = FamilyDataStore()
        store.members = [
            makeMember(id: "child-1", name: "Ari", role: .child)
        ]
        store.todos = [
            makeTodo(id: "member-done", subjectKind: .member, subjectMemberId: "child-1", status: .done),
            makeTodo(id: "member-missing", subjectKind: .member, subjectMemberId: "missing"),
            makeTodo(id: "family", subjectKind: .family),
            makeTodo(id: "undetermined", subjectKind: .undetermined)
        ]

        let allStats = store.memberStats()
        #expect(allStats.contains { $0.name == "Ari" && $0.completed == 1 && $0.total == 1 })
        #expect(allStats.contains { $0.name == AppStrings.localized("app.subject.member", defaultValue: "Member") })
        #expect(allStats.contains { $0.name == AppStrings.localized("app.subject.family", defaultValue: "Family") })
        #expect(allStats.contains { $0.name == AppStrings.localized("app.subject.undetermined", defaultValue: "Undetermined") })
        #expect(!store.memberStats(for: .all).isEmpty)

        #expect(store.subjectDisplayName(for: store.todos[0]) == "Ari")
        #expect(store.subjectDisplayName(for: store.todos[1]) == nil)
        #expect(store.subjectDisplayName(for: store.todos[2]) == AppStrings.localized("app.subject.family", defaultValue: "Family"))
        #expect(store.subjectDisplayName(for: store.todos[3]) == AppStrings.localized("app.subject.undetermined", defaultValue: "Undetermined"))
    }

    @Test("home filters can include unguided todos and be cleared")
    @MainActor func homeFiltersIncludeUnguidedAndClear() {
        let store = FamilyDataStore()
        let guided = makeTodo(id: "guided", guideId: "guide-1", subjectKind: .member, subjectMemberId: "child-1")
        let unguided = makeTodo(id: "unguided", guideId: nil, subjectKind: .member, subjectMemberId: "child-1")
        let otherMember = makeTodo(id: "other", guideId: nil, subjectKind: .member, subjectMemberId: "child-2")

        store.setHomeFilters(memberIds: ["child-1"], guideIds: [], includesUnguided: true)
        #expect(store.applyHomeFilters(to: [guided, unguided, otherMember]).map(\.id) == ["guided", "unguided"])

        store.clearHomeFilters()
        #expect(!store.hasHomeFilters)
        #expect(store.applyHomeFilters(to: [guided, unguided, otherMember]).count == 3)
    }

    @Test("loadIfNeeded populates family state from repositories once")
    @MainActor func loadIfNeededPopulatesFamilyStateOnce() async {
        let todoRepo = MockTodoRepository()
        let userRepo = MockUserRepository()
        todoRepo.stubbedMembers = [makeMember(id: "child-1", role: .child)]
        todoRepo.stubbedGuides = [
            GuideRecord(id: "active-1", sourceGuideId: "kr_birth_preparation", anchorType: .birthDate)
        ]
        userRepo.stubbedFamilyId = "family-1"
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: MockFamilyRepository(), userRepo: userRepo)

        await store.loadIfNeeded(uid: "user-1")
        await store.loadIfNeeded(uid: "user-1")

        #expect(store.currentUserId == "user-1")
        #expect(store.familyId == "family-1")
        #expect(store.members.map(\.id) == ["child-1"])
        #expect(store.activeGuides.map(\.id) == ["active-1"])
        #expect(store.isLoaded)
        #expect(userRepo.fetchFamilyIdCallCount == 1)
        #expect(todoRepo.fetchMembersCallCount == 1)
        #expect(todoRepo.fetchGuidesCallCount == 1)
        #expect(todoRepo.listenToTodosCallCount == 1)
    }

    @Test("activity feed guard and success paths update loading state")
    @MainActor func activityFeedGuardAndSuccess() async {
        let todoRepo = MockTodoRepository()
        let now = Date()
        todoRepo.stubbedActivities = [
            TodoActivity(
                id: "activity-1",
                actorMemberId: "parent-1",
                action: .todoDone,
                targetTodoIds: ["todo-1"],
                beforeSnapshot: [],
                afterSnapshot: [],
                createdAt: now
            )
        ]
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())

        await store.loadActivityFeed(startDate: now.addingTimeInterval(-60), endDate: now.addingTimeInterval(60))
        #expect(store.activityFeed.isEmpty)
        #expect(!store.isActivityFeedLoading)

        store.familyId = "family-1"
        await store.loadActivityFeed(startDate: now.addingTimeInterval(-60), endDate: now.addingTimeInterval(60))
        #expect(store.activityFeed.map(\.id) == ["activity-1"])
        #expect(!store.isActivityFeedLoading)
    }

    @Test("createFromGuide reports missing family before repository call")
    @MainActor func createFromGuideRequiresLoadedFamily() async {
        let store = FamilyDataStore(todoRepo: MockTodoRepository(), familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        guard let guide = GuideLoader.loadAll().first else {
            Issue.record("expected bundled guides")
            return
        }

        do {
            try await store.createFromGuide(
                guide: guide,
                memberId: "child-1",
                anchorDate: Date()
            )
            Issue.record("expected missing family error")
        } catch {
            #expect(error.localizedDescription == "Family not loaded. Please try again.")
        }
    }

    private func makeMember(
        id: String,
        name: String? = nil,
        role: MemberRole,
        gender: String = "unknown",
        archivedAt: Date? = nil,
        deletedAt: Date? = nil
    ) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: name ?? id
                .split(separator: "-")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " "),
            role: role.rawValue,
            gender: gender,
            isBorn: true,
            birthDate: nil,
            archivedAt: archivedAt,
            deletedAt: deletedAt
        )
    }

    private func makeTodo(
        id: String,
        guideId: String? = nil,
        subjectKind: SubjectKind = .family,
        subjectMemberId: String? = nil,
        windowStart: String = Date().isoDateString,
        windowEnd: String? = nil,
        status: TodoStatus = .pending
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            title: "Todo \(id)",
            subjectKindOverride: subjectKind,
            subjectMemberIdOverride: subjectMemberId,
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd ?? windowStart,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
