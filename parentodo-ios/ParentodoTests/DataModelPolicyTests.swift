import Foundation
import Testing
@testable import Parentodo

@Suite("Data model policy")
struct DataModelPolicyTests {

    @Test("TodoStatus exposes new lifecycle values while keeping legacy open transitional")
    func todoStatusLifecycle() {
        #expect(TodoStatus.pending.rawValue == "pending")
        #expect(TodoStatus.done.isTerminal)
        #expect(TodoStatus.skipped.isTerminal)
        #expect(TodoStatus.archived.isTerminal)
        #expect(TodoStatus.deleted.isTerminal)
        #expect(TodoStatus.pending.isActive)
        #expect(TodoStatus.open.isActive)
    }

    @Test("TodoStatus transition policy preserves archive before deleted")
    func todoStatusTransitionPolicy() {
        #expect(TodoStatus.pending.canTransition(to: .done))
        #expect(TodoStatus.done.canTransition(to: .pending))
        #expect(TodoStatus.pending.canTransition(to: .archived))
        #expect(TodoStatus.archived.canTransition(to: .deleted))
        #expect(!TodoStatus.pending.canTransition(to: .deleted))
        #expect(!TodoStatus.deleted.canTransition(to: .pending))
    }

    @Test("MemberRole and anchor policy use Firestore-safe raw values")
    func memberAndAnchorPolicyRawValues() {
        #expect(MemberRole.parent.rawValue == "parent")
        #expect(MemberRole.child.rawValue == "child")
        #expect(AnchorKind.birthDate.rawValue == "birth_date")
        #expect(AnchorKind.dueDate.rawValue == "due_date")
        #expect(AnchorKind.schoolEntryDate.rawValue == "school_entry_date")
    }

    @Test("DateComponents policy adds fields before a single calendar application")
    func dateComponentsPolicyAddsBeforeCalendarApplication() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31, hour: 12)))
        let oneMonth = DateComponents(month: 1)
        let combined = oneMonth.addingTodoSchedulingFields(oneMonth)

        let once = try #require(combined.applyingAsSingleTodoOffset(to: start, calendar: calendar))
        let first = try #require(oneMonth.applyingAsSingleTodoOffset(to: start, calendar: calendar))
        let repeated = try #require(oneMonth.applyingAsSingleTodoOffset(to: first, calendar: calendar))

        #expect(combined == DateComponents(month: 2))
        #expect(calendar.component(.month, from: once) == 3)
        #expect(calendar.component(.day, from: once) == 31)
        #expect(once != repeated)
    }

    @Test("DateComponents policy rejects unsupported fields")
    func dateComponentsPolicyRejectsUnsupportedFields() {
        let allowed = DateComponents(year: 1, month: 2, day: 3)
            .addingTodoSchedulingFields(DateComponents(weekOfYear: 1))
        let unsupported = DateComponents(hour: 1, weekOfMonth: 2)

        #expect(allowed.usesOnlyTodoSchedulingFields)
        #expect(unsupported.unsupportedTodoSchedulingFields == ["hour", "weekOfMonth"])
        #expect(unsupported.applyingAsSingleTodoOffset(to: Date()) == nil)
    }

    @Test("ShiftIntent codable round-trip preserves relative and pinned intent")
    func shiftIntentCodableRoundTrip() throws {
        let intents: [ShiftIntent] = [
            .none,
            .relativeOffset(DateComponents(day: 3)),
            .pinned(
                windowStart: Date(timeIntervalSince1970: 1_000),
                windowEnd: Date(timeIntervalSince1970: 2_000),
                precision: .day
            )
        ]

        for intent in intents {
            let data = try JSONEncoder().encode(intent)
            let decoded = try JSONDecoder().decode(ShiftIntent.self, from: data)
            #expect(decoded == intent)
        }
    }

    @Test("Todo persistence validator enforces subject, anchor, and pinned-window invariants")
    func todoPersistenceValidatorCoreInvariants() throws {
        let validPinned = makeContract(anchorRef: nil, scheduleRule: nil, shiftIntent: pinnedIntent())
        try validPinned.validatePersistence()

        let missingMember = makeContract(subjectKind: .member, subjectMemberId: nil, shiftIntent: pinnedIntent())
        #expect(missingMember.validationErrors().contains(.memberSubjectRequiresMemberId))

        let strayMember = makeContract(subjectKind: .family, subjectMemberId: "child-1", shiftIntent: pinnedIntent())
        #expect(strayMember.validationErrors().contains(.onlyMemberSubjectCanStoreMemberId))

        let anchoredWithoutRef = makeContract(scheduleRule: ScheduleRule(distance: DateComponents(day: 1)))
        #expect(anchoredWithoutRef.validationErrors().contains(.anchorDrivenTodoRequiresAnchorRef))

        let floatingRelative = makeContract(shiftIntent: .relativeOffset(DateComponents(day: 1)))
        #expect(floatingRelative.validationErrors().contains(.floatingTodoRequiresPinnedWindow))

        let invalidPinned = makeContract(shiftIntent: .pinned(
            windowStart: Date(timeIntervalSince1970: 2_000),
            windowEnd: Date(timeIntervalSince1970: 1_000),
            precision: .day
        ))
        #expect(invalidPinned.validationErrors().contains(.pinnedWindowStartAfterEnd))
    }

    @Test("Todo persistence validator checks scheduling component fields")
    func todoPersistenceValidatorChecksDateComponents() {
        let invalidRule = ScheduleRule(
            distance: DateComponents(day: 1),
            minIntervalFromPrevious: DateComponents(hour: 2)
        )
        let invalidTodo = makeContract(
            anchorRef: AnchorRef(memberId: "child-1", kind: .birthDate),
            scheduleRule: invalidRule,
            shiftIntent: .relativeOffset(DateComponents(minute: 5))
        )

        let errors = invalidTodo.validationErrors()
        #expect(errors.contains(.unsupportedDateComponents(
            context: "scheduleRule.minInterval",
            fields: ["hour"]
        )))
        #expect(errors.contains(.unsupportedDateComponents(
            context: "shiftIntent.relativeOffset",
            fields: ["minute"]
        )))
    }

    @Test("GuideSubscription is one guide-member pair with lifecycle metadata")
    func guideSubscriptionPairLifecycle() {
        let subscription = GuideSubscription(
            id: "sub-1",
            guideId: "guide-1",
            subjectMemberId: "child-1",
            anchorRef: AnchorRef(memberId: "child-1", kind: .birthDate),
            guideVersion: 3,
            startedAt: Date(timeIntervalSince1970: 1_000),
            pendingUpgradeTo: 4
        )

        #expect(subscription.isActive)
        #expect(subscription.guideVersion == 3)
        #expect(subscription.pendingUpgradeTo == 4)
        #expect(subscription.subjectMemberId == "child-1")
    }

    @Test("GuideRecord projects legacy guide docs to guide-member subscriptions")
    func guideRecordProjectsSubscriptions() {
        let record = GuideRecord(
            id: "guide-doc-1",
            sourceGuideId: "bundle-guide-1",
            anchorType: .dueDate,
            assignedMemberIds: ["child-1", "child-2"]
        )

        let subscriptions = record.guideSubscriptions

        #expect(subscriptions.count == 2)
        #expect(subscriptions[0].id == "guide-doc-1:child-1")
        #expect(subscriptions[0].guideId == "bundle-guide-1")
        #expect(subscriptions[0].subjectMemberId == "child-1")
        #expect(subscriptions[0].anchorRef?.kind == .dueDate)
        #expect(subscriptions[0].isActive)
        #expect(subscriptions[1].isActive)
    }

    @Test("Todo projects legacy fields to subject, shift, snapshot, and persistence contract")
    func todoProjectsPolicyContractAndSnapshot() throws {
        let familyTodo = makeTodo(
            assignedMemberId: nil,
            scheduleRule: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-03",
            precision: .week
        )

        #expect(familyTodo.subjectKind == .family)
        #expect(familyTodo.subjectMemberId == nil)
        #expect(familyTodo.activitySnapshot.windowStart.isoDateString == "2026-05-01")
        #expect(familyTodo.activitySnapshot.windowEnd.isoDateString == "2026-05-03")
        #expect(familyTodo.persistenceContract.validationErrors().isEmpty)

        let memberTodo = makeTodo(
            assignedMemberId: "child-1",
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            precision: .day
        )

        #expect(memberTodo.subjectKind == .member)
        #expect(memberTodo.persistenceContract.anchorRef?.memberId == "child-1")
        #expect(memberTodo.persistenceContract.anchorRef?.kind == .birthDate)
        try memberTodo.persistenceContract.validatePersistence()
    }

    private func pinnedIntent() -> ShiftIntent {
        .pinned(
            windowStart: Date(timeIntervalSince1970: 1_000),
            windowEnd: Date(timeIntervalSince1970: 2_000),
            precision: .day
        )
    }

    private func makeContract(
        subjectKind: SubjectKind = .family,
        subjectMemberId: String? = nil,
        anchorRef: AnchorRef? = nil,
        scheduleRule: ScheduleRule? = nil,
        shiftIntent: ShiftIntent = .none
    ) -> TodoContract {
        TodoContract(
            id: "todo-1",
            guideId: nil,
            guideItemId: nil,
            title: "Check policy",
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            anchorOffset: nil,
            scheduleRule: scheduleRule,
            shiftIntent: shiftIntent,
            status: .pending
        )
    }

    private func makeTodo(
        assignedMemberId: String?,
        scheduleRule: ScheduleRule?,
        windowStart: String,
        windowEnd: String,
        precision: Precision
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            guideItemId: nil,
            title: "Check policy",
            assignedMemberId: assignedMemberId,
            scheduleRule: scheduleRule,
            userDeltaDays: 0,
            sortOrder: Int.max,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
