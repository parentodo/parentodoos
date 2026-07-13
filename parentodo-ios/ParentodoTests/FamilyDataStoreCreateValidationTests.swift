import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore create validation", .serialized) @MainActor
struct FamilyDataStoreCreateValidationTests {
    @Test("custom create rejects conflicting family subject before repository write")
    func customCreateRejectsConflictingFamilySubjectBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)

        await expectCreateError("Family Todos cannot include selected members.") {
            try await store.createCustomTodos(
                request: CustomTodoCreationRequest(
                    title: "Family Todo",
                    memberIds: ["child-1"],
                    subjectKind: .family,
                    guideId: nil,
                    windowStart: "2026-05-01",
                    windowEnd: "2026-05-01",
                    precision: .day,
                    dueAt: nil
                )
            )
        }

        #expect(repo.createCustomTodosCalled == false)
    }

    @Test("custom create rejects stale member subject before repository write")
    func customCreateRejectsStaleMemberSubjectBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)

        await expectCreateError("Choose an active family member before saving.") {
            try await store.createCustomTodos(
                request: CustomTodoCreationRequest(
                    title: "Stale Member Todo",
                    memberIds: ["missing-child"],
                    subjectKind: .member,
                    guideId: nil,
                    windowStart: "2026-05-01",
                    windowEnd: "2026-05-01",
                    precision: .day,
                    dueAt: nil
                )
            )
        }

        #expect(repo.createCustomTodosCalled == false)
    }

    @Test("custom create rejects archived member subject before repository write")
    func customCreateRejectsArchivedMemberSubjectBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.members.append(
            FamilyMemberInfo(
                id: "archived-child",
                name: "Archived Child",
                role: MemberRole.child.rawValue,
                gender: "Boy",
                isBorn: true,
                birthDate: nil,
                archivedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )

        await expectCreateError("Choose an active family member before saving.") {
            try await store.createCustomTodos(
                request: CustomTodoCreationRequest(
                    title: "Archived Member Todo",
                    memberIds: ["archived-child"],
                    subjectKind: .member,
                    guideId: nil,
                    windowStart: "2026-05-01",
                    windowEnd: "2026-05-01",
                    precision: .day,
                    dueAt: nil
                )
            )
        }

        #expect(repo.createCustomTodosCalled == false)
    }

    @Test("custom create rejects blank title before repository write")
    func customCreateRejectsBlankTitleBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)

        await expectCreateError("Enter a Todo title before saving.") {
            try await store.createCustomTodos(
                request: CustomTodoCreationRequest(
                    title: " \n ",
                    memberIds: [],
                    subjectKind: .undetermined,
                    guideId: nil,
                    windowStart: "2026-05-01",
                    windowEnd: "2026-05-01",
                    precision: .day,
                    dueAt: nil
                )
            )
        }

        #expect(repo.createCustomTodosCalled == false)
    }

    @Test("custom create rejects invalid window before repository write")
    func customCreateRejectsInvalidWindowBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)

        await expectCreateError("Todo schedule start must be on or before the end date.") {
            try await store.createCustomTodos(
                request: CustomTodoCreationRequest(
                    title: "Bad Window",
                    memberIds: [],
                    subjectKind: .undetermined,
                    guideId: nil,
                    windowStart: "2026-05-03",
                    windowEnd: "2026-05-01",
                    precision: .day,
                    dueAt: nil
                )
            )
        }

        #expect(repo.createCustomTodosCalled == false)
    }

    @Test("custom create rejects malformed civil dates before repository write")
    func customCreateRejectsMalformedCivilDatesBeforeRepositoryWrite() async {
        for invalid in ["2026-05-01T00:00:00Z", "2026-02-30", "2026-5-01", "2025-02-29"] {
            let repo = MockTodoRepository()
            let store = makeStore(repo: repo)

            await expectCreateError("Choose a valid date-only schedule before saving this Todo.") {
                try await store.createCustomTodos(
                    request: CustomTodoCreationRequest(
                        title: "Bad Date Shape",
                        memberIds: [],
                        subjectKind: .undetermined,
                        guideId: nil,
                        windowStart: invalid,
                        windowEnd: "2026-05-01",
                        precision: .day,
                        dueAt: nil
                    )
                )
            }

            #expect(repo.createCustomTodosCalled == false)
        }
    }

    @Test("repository custom create rejects invalid windows before persistence starts")
    @MainActor func repositoryCustomCreateRejectsInvalidWindowsBeforePersistence() async {
        for invalidWindow in [
            (
                start: "2026-05-03",
                end: "2026-05-01",
                error: "Todo schedule start must be on or before the end date."
            ),
            (
                start: "2026-05-01",
                end: "2026-05-01T00:00:00Z",
                error: "Choose a valid date-only schedule before saving this Todo."
            ),
            (
                start: "2026-02-30",
                end: "2026-03-01",
                error: "Choose a valid date-only schedule before saving this Todo."
            ),
            (
                start: "2026-5-01",
                end: "2026-05-02",
                error: "Choose a valid date-only schedule before saving this Todo."
            ),
            (
                start: "2025-02-29",
                end: "2025-03-01",
                error: "Choose a valid date-only schedule before saving this Todo."
            )
        ] {
            let repo = TodoRepository()

            await expectCreateError(invalidWindow.error) {
                try await repo.createCustomTodos(
                    familyId: "family-1",
                    request: TodoCustomTodoRequest(
                        title: "Repository Bad Window",
                        memberIds: [],
                        subjectKind: .undetermined,
                        guideId: nil,
                        windowStart: invalidWindow.start,
                        windowEnd: invalidWindow.end,
                        precision: .day,
                        dueAt: nil,
                        actorMemberId: "parent-1"
                    )
                )
            }

        }
    }

    @Test("guide create rejects missing member before repository write")
    func guideCreateRejectsMissingMemberBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)

        await expectCreateError("Choose a member before creating guide Todos.") {
            try await store.createFromGuide(
                guide: makeGuide(),
                memberId: " ",
                anchorDate: Date()
            )
        }

        #expect(repo.createTodosCalled == false)
    }

    @Test("guide create rejects blank item title before repository write")
    func guideCreateRejectsBlankItemTitleBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let guide = makeGuide(
            items: [
                GuideItem(
                    id: "blank-title",
                    title: " ",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )

        await expectCreateError("Guide contains an invalid Todo item.") {
            try await store.createFromGuide(
                guide: guide,
                memberId: "child-1",
                anchorDate: Date()
            )
        }

        #expect(repo.createTodosCalled == false)
    }

    @Test("guide create rejects invalid schedule rule before repository write")
    func guideCreateRejectsInvalidScheduleRuleBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let guide = makeGuide(
            items: [
                GuideItem(
                    id: "bad-rule",
                    title: "Invalid Rule",
                    scheduleRule: ScheduleRule(distance: DateComponents(hour: 1)),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )

        await expectCreateError("scheduleRule.distance uses unsupported schedule fields: hour.") {
            try await store.createFromGuide(
                guide: guide,
                memberId: "child-1",
                anchorDate: Date()
            )
        }

        #expect(repo.createTodosCalled == false)
    }

    @Test("guide create rejects unsupported target schedule fields before repository write")
    func guideCreateRejectsUnsupportedTargetBeforeRepositoryWrite() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let guide = makeGuide(
            items: [
                GuideItem(
                    id: "bad-target",
                    title: "Invalid Target",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 1),
                        target: DateComponents(minute: 30)
                    ),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )

        await expectCreateError("Guide Todo schedule target uses unsupported fields: minute.") {
            try await store.createFromGuide(
                guide: guide,
                memberId: "child-1",
                anchorDate: Date()
            )
        }

        #expect(repo.createTodosCalled == false)
    }

    @Test("repository guide create rejects unsupported schedule fields before persistence starts")
    @MainActor func repositoryGuideCreateRejectsUnsupportedScheduleFieldsBeforePersistence() async {
        let invalidRules: [(rule: ScheduleRule, error: String)] = [
            (
                ScheduleRule(calendar: .iso8601, distance: DateComponents(day: 1)),
                "Guide Todo schedule calendar must be Gregorian."
            ),
            (
                ScheduleRule(distance: DateComponents(hour: 1)),
                "scheduleRule.distance uses unsupported schedule fields: hour."
            ),
            (
                ScheduleRule(distance: DateComponents(day: 1), target: DateComponents(minute: 30)),
                "Guide Todo schedule target uses unsupported fields: minute."
            ),
            (
                ScheduleRule(
                    distance: DateComponents(day: 1),
                    windowDuration: .components(DateComponents(second: 30))
                ),
                "Guide Todo window duration uses unsupported fields: second."
            ),
            (
                ScheduleRule(
                    distance: DateComponents(day: 1),
                    minIntervalFromPrevious: DateComponents(nanosecond: 1)
                ),
                "scheduleRule.minInterval uses unsupported schedule fields: nanosecond."
            )
        ]

        for invalidRule in invalidRules {
            let repo = TodoRepository()
            await expectCreateError(invalidRule.error) {
                try await repo.createFromGuide(
                    familyId: "family-1",
                    guide: makeGuide(
                        items: [
                            GuideItem(
                                id: "invalid-schedule",
                                title: "Invalid Schedule",
                                scheduleRule: invalidRule.rule,
                                sortOrder: 1,
                                taskType: nil
                            )
                        ]
                    ),
                    memberId: "child-1",
                    anchorDate: Date(),
                    actorMemberId: "parent-1"
                )
            }
        }
    }

    @Test("create document preflight rejects blank Todo id before write")
    func createDocumentPreflightRejectsBlankTodoIdBeforeWrite() {
        #expect {
            try TodoCreateMutationValidator.validateTodoDocumentCreate(
                request: TodoDocumentCreateValidationRequest(
                    todoId: " ",
                    title: "Valid Todo",
                    subjectKind: .family,
                    subjectMemberId: nil,
                    guideId: nil,
                    subscriptionId: nil,
                    anchorRef: nil,
                    anchorOffset: nil,
                    scheduleRule: nil,
                    shiftIntent: .pinned(
                        start: "1970-01-01",
                        end: "1970-01-01",
                        precision: .day
                    ),
                    status: .pending
                )
            )
        } throws: { error in
            error.localizedDescription == "Unable to create a valid Todo ID. Please try again."
        }
    }
    @Test("prepareFamilyContext loads the active actor before guide creation")
    func prepareFamilyContextLoadsActorBeforeGuideCreation() async throws {
        let repo = MockTodoRepository()
        repo.stubbedMembers = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
        let store = FamilyDataStore(todoRepo: repo)

        try await store.prepareFamilyContext(familyId: "family-1", uid: "user-1")
        try await store.createFromGuide(
            guide: makeGuide(),
            memberId: "child-1",
            anchorDate: Date()
        )

        #expect(store.familyId == "family-1")
        #expect(store.currentUserId == "user-1")
        #expect(store.isLoaded)
        #expect(repo.fetchMembersCallCount == 1)
        #expect(repo.fetchGuidesCallCount == 1)
        #expect(repo.capturedActorMemberId == "parent-1")
    }
}

private extension FamilyDataStoreCreateValidationTests {
    private func makeStore(repo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            ),
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "Boy",
                isBorn: true,
                birthDate: nil
            )
        ]
        return store
    }

    private func makeGuide(items: [GuideItem]? = nil) -> Guide {
        Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Guide subtitle",
            icon: "calendar",
            items: items ?? [
                GuideItem(
                    id: "item-1",
                    title: "Guide Todo",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )
    }

    private func expectCreateError(
        _ expectedMessage: String,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected create validation to throw")
        } catch {
            #expect(error.localizedDescription == expectedMessage)
        }
    }
}
