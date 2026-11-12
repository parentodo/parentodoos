import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Data model policy")
struct DataModelPolicyTests {

    @Test("TodoStatus exposes current lifecycle values")
    func todoStatusLifecycle() {
        #expect(TodoStatus.pending.rawValue == "pending")
        #expect(TodoStatus.done.isTerminal)
        #expect(TodoStatus.skipped.isTerminal)
        #expect(TodoStatus.archived.isTerminal)
        #expect(TodoStatus.pending.isActive)
    }

    @Test("TodoStatus transition policy permits only current lifecycle states")
    func todoStatusTransitionPolicy() {
        #expect(TodoStatus.pending.canTransition(to: .done))
        #expect(TodoStatus.pending.canTransition(to: .skipped))
        #expect(TodoStatus.done.canTransition(to: .pending))
        #expect(TodoStatus.pending.canTransition(to: .archived))
        #expect(TodoStatus.archived.canTransition(to: .done))
        #expect(TodoStatus.archived.canTransition(to: .pending))
        #expect(TodoStatus.archived.canTransition(to: .skipped))
    }

    @Test("MemberRole and anchor policy use Firestore-safe raw values")
    func memberAndAnchorPolicyRawValues() {
        #expect(MemberRole.parent.rawValue == "parent")
        #expect(MemberRole.child.rawValue == "child")
        #expect(AnchorKind.birthDate.rawValue == "birth_date")
        #expect(AnchorKind.dueDate.rawValue == "due_date")
        #expect(AnchorKind.schoolEntryDate.rawValue == "school_entry_date")
        #expect(AnchorKind.weddingDate.rawValue == "wedding_date")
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
        var unsupported = DateComponents(
            calendar: Calendar(identifier: .buddhist),
            timeZone: TimeZone(secondsFromGMT: 0)
        )
        unsupported.hour = 1
        unsupported.weekOfMonth = 2

        #expect(allowed.usesOnlyTodoSchedulingFields)
        #expect(unsupported.unsupportedTodoSchedulingFields == ["calendar", "timeZone", "hour", "weekOfMonth"])
        #expect(unsupported.applyingAsSingleTodoOffset(to: Date()) == nil)
    }

    @Test("ShiftIntent unchanged Codable round-trip")
    func shiftIntentUnchangedCodableRoundTrip() throws {
        let encoded = try JSONEncoder().encode(ShiftIntent.unchanged)
        let decoded = try JSONDecoder().decode(ShiftIntent.self, from: encoded)

        #expect(decoded == .unchanged)
    }

    @Test("ShiftIntent unchanged encodes legacy kind none")
    func shiftIntentUnchangedEncodesLegacyKindNone() throws {
        let encoded = try JSONEncoder().encode(ShiftIntent.unchanged)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: String])

        #expect(object == ["kind": "none"])
    }

    @Test("ShiftIntent decodes legacy kind none as unchanged")
    func shiftIntentDecodesLegacyKindNoneAsUnchanged() throws {
        let legacyData = Data(#"{"kind":"none"}"#.utf8)
        let decoded = try JSONDecoder().decode(ShiftIntent.self, from: legacyData)

        #expect(decoded == .unchanged)
    }

    @Test("ShiftIntent Codable round-trip preserves relative and pinned intent")
    func shiftIntentCodableRoundTrip() throws {
        let intents: [ShiftIntent] = [
            .relativeOffset(DateComponents(day: 3)),
            .pinned(start: "2026-01-01", end: "2026-01-02", precision: .day)
        ]

        for intent in intents {
            let data = try JSONEncoder().encode(intent)
            let decoded = try JSONDecoder().decode(ShiftIntent.self, from: data)
            #expect(decoded == intent)
        }
    }

    @Test("Pinned schedule action preserves civil-date authority")
    func pinnedScheduleActionUsesCivilDates() throws {
        let todo = makeTodo(
            subjectKind: .member,
            subjectMemberId: "child-1",
            scheduleRule: nil,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-02",
            precision: .day,
            guideId: "guide-1"
        )
        let shifted = try ScheduleShiftService.shiftSolo(
            target: todo,
            allTodos: [todo],
            offset: DateComponents(day: 2),
            intent: .pinned
        )
        #expect(shifted[0].shiftIntent == .pinned(
            start: "2026-06-03", end: "2026-06-04", precision: .day
        ))
    }
    @Test("Todo persistence validator enforces subject, anchor, and pinned-window invariants")
    func todoPersistenceValidatorCoreInvariants() throws {
        let validPinned = makeContract(anchorRef: nil, scheduleRule: nil, shiftIntent: pinnedIntent())
        try validPinned.validatePersistence()

        let blankId = makeContract(id: " ", shiftIntent: pinnedIntent())
        #expect(blankId.validationErrors().contains(.blankTodoId))

        let blankTitle = makeContract(title: " ", shiftIntent: pinnedIntent())
        #expect(blankTitle.validationErrors().contains(.blankTodoTitle))

        let missingMember = makeContract(subjectKind: .member, subjectMemberId: nil, shiftIntent: pinnedIntent())
        #expect(missingMember.validationErrors().contains(.memberSubjectRequiresMemberId))

        let strayMember = makeContract(subjectKind: .family, subjectMemberId: "child-1", shiftIntent: pinnedIntent())
        #expect(strayMember.validationErrors().contains(.onlyMemberSubjectCanStoreMemberId))

        let anchoredWithoutRef = makeContract(scheduleRule: ScheduleRule(distance: DateComponents(day: 1)))
        #expect(anchoredWithoutRef.validationErrors().contains(.anchorDrivenTodoRequiresAnchorRef))

        let floatingRelative = makeContract(shiftIntent: .relativeOffset(DateComponents(day: 1)))
        #expect(floatingRelative.validationErrors().contains(.floatingTodoRequiresPinnedWindow))

        let invalidPinned = makeContract(shiftIntent: .pinned(
            start: "2026-06-02",
            end: "2026-06-01",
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
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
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
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
            guideVersion: 3,
            startedAt: Date(timeIntervalSince1970: 1_000),
            pendingUpgradeTo: 4
        )

        #expect(subscription.isActive)
        #expect(subscription.guideVersion == 3)
        #expect(subscription.pendingUpgradeTo == 4)
        #expect(subscription.subjectMemberId == "child-1")
    }

    @Test("Resubscribe only clears a subscription that is unsubscribed")
    func guideSubscriptionResubscribeDecision() {
        // H7b: an active subscription is left untouched, an unsubscribed one is restored.
        #expect(!TodoRepository.needsGuideSubscriptionResubscribe(nil))
        #expect(!TodoRepository.needsGuideSubscriptionResubscribe(["guide_id": "guide-1"]))
        #expect(!TodoRepository.needsGuideSubscriptionResubscribe(["unsubscribed_at": NSNull()]))
        #expect(TodoRepository.needsGuideSubscriptionResubscribe([
            "unsubscribed_at": Timestamp(date: Date(timeIntervalSince1970: 1_000))
        ]))
    }

    @Test("GuideRecord uses subscription records instead of legacy assignee arrays")
    func guideRecordProjectsSubscriptions() {
        let record = GuideRecord(
            id: "guide-doc-1",
            sourceGuideId: "bundle-guide-1",
            anchorType: .dueDate,
            subscriptions: [
                GuideSubscription(
                    id: "sub-1",
                    guideId: "bundle-guide-1",
                    subjectMemberId: "child-1",
                    anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .dueDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 0)
                ),
                GuideSubscription(
                    id: "sub-2",
                    guideId: "bundle-guide-1",
                    subjectMemberId: "child-2",
                    anchorRef: AnchorRef(ownerMemberId: "child-2", kind: .dueDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 0)
                )
            ]
        )

        let subscriptions = record.guideSubscriptions

        #expect(subscriptions.count == 2)
        #expect(subscriptions[0].id == "sub-1")
        #expect(subscriptions[0].guideId == "bundle-guide-1")
        #expect(subscriptions[0].subjectMemberId == "child-1")
        #expect(subscriptions[0].anchorRef?.kind == .dueDate)
        #expect(subscriptions[0].isActive)
        #expect(subscriptions[1].isActive)
    }

    @Test("Todo projects Phase 1 subject, shift, snapshot, and persistence contract")
    func todoProjectsPolicyContractAndSnapshot() throws {
        let familyTodo = makeTodo(
            scheduleRule: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-03",
            precision: .week
        )

        #expect(familyTodo.subjectKind == .family)
        #expect(familyTodo.subjectMemberId == nil)
        #expect(familyTodo.persistenceContract.validationErrors().isEmpty)

        let memberTodo = makeTodo(
            subjectKind: .member,
            subjectMemberId: "child-1",
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            precision: .day
        )

        #expect(memberTodo.subjectKind == .member)
        #expect(memberTodo.persistenceContract.anchorRef?.ownerMemberId == "child-1")
        #expect(memberTodo.persistenceContract.anchorRef?.kind == .birthDate)
        try memberTodo.persistenceContract.validatePersistence()
    }

    private func pinnedIntent() -> ShiftIntent {
        .pinned(start: "2026-01-01", end: "2026-01-02", precision: .day)
    }

    private func makeContract(
        id: String = "todo-1",
        title: String = "Check policy",
        subjectKind: SubjectKind = .family,
        subjectMemberId: String? = nil,
        anchorRef: AnchorRef? = nil,
        scheduleRule: ScheduleRule? = nil,
        shiftIntent: ShiftIntent = .unchanged
    ) -> TodoContract {
        TodoContract(
            id: id,
            guideId: nil,
            title: title,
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
        subjectKind: SubjectKind? = nil,
        subjectMemberId: String? = nil,
        anchorRef: AnchorRef? = nil,
        scheduleRule: ScheduleRule?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        guideId: String? = nil
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: guideId,
            title: "Check policy",
            subjectKindOverride: subjectKind,
            subjectMemberIdOverride: subjectMemberId,
            anchorRef: anchorRef,
            scheduleRule: scheduleRule,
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
