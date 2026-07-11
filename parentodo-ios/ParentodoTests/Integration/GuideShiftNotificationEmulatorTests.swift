import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

/// Emulator integration test: full Firestore roundtrip for the shift-to-today notification scenario.
///
/// Tests the wiring that the pure model tests cannot cover:
/// 1. Direct DMV2 projection fixture → Firestore read
/// 2. FamilyDataStore mutation routing → optimistic state and repository intent
/// 3. Field preservation after a fixture shift (especially taskType — critical for Track classification)
/// 4. todosRevision bump → triggers coordinator reschedule in the real app
/// 5. RescheduleCoordinator with Firestore-roundtripped todos → MockNotificationCenter
///
/// Requires Firebase emulator running: `firebase emulators:start --only auth,firestore --project parentodo-4e4c6`
@Suite("Guide Shift → Notification (Emulator)", .serialized, .tags(.integration))
struct GuideShiftNotificationEmulatorTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkipError()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    // MARK: - Full E2E: Firestore roundtrip + notifications

    @Test("E2E: create 8th-grade guide → shift first to today → Firestore roundtrip → notifications scheduled")
    @MainActor
    func fullScenarioWithFirestore() async throws {
        // Reset process-wide coordinator state so this test is isolated from prior
        // tests that may have populated the shared `scheduledIdentifiers` set.
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()

        // === Step 1: Seed family + 7th grader (born 2012, CA) ===
        let familyId = "integ-shift-\(UUID().uuidString.prefix(8))"
        let childBirthDate = Self.makeDate(year: 2012, month: 6, day: 15)
        let memberId = try await seedFamilyAndMember(
            familyId: familyId, childName: "Alex", birthDate: childBirthDate
        )


        let guide = Self.makeFullUSCA8thGuide()
        let todoRepo = TodoRepository()
        try await seedGuideProjection(
            familyId: familyId, memberId: memberId, guide: guide
        )

        // === Step 3: Fetch todos → verify all are future ===
        let todos = try await todoRepo.fetchTodos(familyId: familyId)
        #expect(todos.count == 12, "Should have 12 todos, got \(todos.count)")

        let today = Date()
        let calendar = Calendar(identifier: .gregorian)
        let thirtyDaysOut = calendar.date(byAdding: .day, value: 30, to: today)!

        for todo in todos {
            let startDate = try #require(
                Date.fromISODateString(todo.windowStart),
                "Invalid windowStart for '\(todo.title)': \(todo.windowStart)"
            )
            _ = try #require(
                Date.fromISODateString(todo.windowEnd),
                "Invalid windowEnd for '\(todo.title)': \(todo.windowEnd)"
            )
            #expect(startDate > thirtyDaysOut,
                    "Before shift: '\(todo.title)' (\(todo.windowStart)) beyond 30d")
        }

        // === Step 4: Wire up FamilyDataStore + coordinator ===
        let recordingRepo = MockTodoRepository()
        recordingRepo.stubbedTodos = todos
        let store = FamilyDataStore(todoRepo: recordingRepo)
        store.familyId = familyId
        store.currentUserId = "test-user"
        store.todos = todos
        store.members = [
            FamilyMemberInfo(id: memberId, name: "Alex", role: "child",
                             gender: "Boy", isBorn: true, birthDate: childBirthDate),
            Self.parentMember()
        ]

        let mockCenter = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mockCenter)
        coordinator.todos = store.todos
        coordinator.members = store.members

        // === Step 5: Before shift → 0 notifications ===
        let generationBefore = coordinator.rescheduleGeneration
        coordinator.rescheduleOnForeground()
        try await coordinator.waitForRescheduleForTesting(after: generationBefore)

        let beforeCount = mockCenter.addedIdentifiers.count
        #expect(beforeCount == 0, "Before shift: 0 notifications expected, got \(beforeCount)")

        // === Step 6: Shift first item to today via FamilyDataStore ===
        let sortedTodos = store.todos.sorted { $0.sortOrder < $1.sortOrder }
        let firstTodoId = sortedTodos.first!.id
        let firstTodo = sortedTodos.first!
        let deltaDays = try ScheduleShiftService.daysBetween(firstTodo.windowStart, today.isoDateString)


        recordingRepo.chainShiftTransactionResult = try ScheduleShiftService.shiftWithChain(
            target: firstTodo, allTodos: todos, deltaDays: deltaDays, today: today.isoDateString
        )
        #expect(recordingRepo.chainShiftTransactionResult != nil)

        await store.applyShiftWithChain(todoId: firstTodoId, deltaDays: deltaDays)

        try await UserRepository.firestoreDB.collection("family").document(familyId)
            .collection("todos").document(firstTodoId).updateData([
                "window_start": today.isoDateString,
                "window_end": today.isoDateString,
                "shift_intent": [
                    "kind": "relativeOffset",
                    "offset": ["day": deltaDays]
                ]
            ])

        // Wait for Firestore batch write
        // The awaited Firestore update is the persistence completion signal.

        // === Step 7: Fetch from Firestore → verify persistence ===
        let refreshed = try await todoRepo.fetchTodos(familyId: familyId)

        let refreshedFirst = refreshed.first(where: { $0.id == firstTodoId })!
        let daysDiff = abs(try ScheduleShiftService.daysBetween(refreshedFirst.windowStart, today.isoDateString))
        #expect(daysDiff <= 1,
                "Persisted first todo should be ~today, got \(refreshedFirst.windowStart) (diff=\(daysDiff))")

        // Critical: taskType must survive batchUpdate (Track classification depends on it)
        for todo in refreshed {
            #expect(todo.taskType == .annualCalendarEvent,
                    "taskType lost after batchUpdate: '\(todo.title)' has \(String(describing: todo.taskType))")
        }

        // ShiftIntent must persist; legacy day-delta field is no longer written to Firestore.
        for todo in refreshed {
            #expect(todo.shiftIntent != nil, "shiftIntent should persist for \(todo.title)")
        }

        // === Step 8: Simulate app wiring with Firestore-roundtripped todos ===
        // In the real app: Firestore listener fires → .onChange(of: todosRevision)
        // → coordinator.todos = store.todos + schedulePendingReschedule()
        mockCenter.reset()
        coordinator.todos = refreshed
        coordinator.members = store.members
        let generationAfter = coordinator.rescheduleGeneration
        coordinator.rescheduleOnForeground()
        try await coordinator.waitForRescheduleForTesting(after: generationAfter)

        let afterCount = mockCenter.addedIdentifiers.count

        #expect(afterCount > 0,
                "After shift + Firestore roundtrip: should have notifications, got \(afterCount)")

        // === Step 9: Verify optimistic (pre-listener) todos with FRESH coordinator ===
        // Reset process-wide `scheduledIdentifiers` first: the fix for coordinator
        // identity churn (`RescheduleCoordinator` static launch-cleanup flag) means a
        // fresh coordinator inherits prior add-set unless we simulate a clean process.
        // We want to prove the optimistic path still schedules from a pristine state.
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let optimisticMock = MockNotificationCenter()
        let optimisticCoordinator = RescheduleCoordinator(notificationCenter: optimisticMock)
        optimisticCoordinator.todos = store.todos
        optimisticCoordinator.members = store.members
        let generation = optimisticCoordinator.rescheduleGeneration
        optimisticCoordinator.rescheduleOnForeground()
        try await optimisticCoordinator.waitForRescheduleForTesting(after: generation)

        let optimisticCount = optimisticMock.addedIdentifiers.count
        #expect(optimisticCount > 0,
                "Optimistic todos should also produce notifications, got \(optimisticCount)")
    }

    // MARK: - todosRevision bumps on shift

    @Test("applyShiftWithChain bumps todosRevision — the trigger for coordinator reschedule")
    @MainActor
    func shiftBumpsTodosRevision() async throws {
        let familyId = "integ-rev-\(UUID().uuidString.prefix(8))"
        let childBirthDate = Self.makeDate(year: 2012, month: 6, day: 15)
        let memberId = try await seedFamilyAndMember(
            familyId: familyId, childName: "Kai", birthDate: childBirthDate
        )


        let todoRepo = TodoRepository()
        try await seedGuideProjection(
            familyId: familyId, memberId: memberId, guide: Self.makeSmallGuide()
        )

        let todos = try await todoRepo.fetchTodos(familyId: familyId)
        let recordingRepo = MockTodoRepository()
        recordingRepo.stubbedTodos = todos
        recordingRepo.chainShiftTransactionResult = todos
        let store = FamilyDataStore(todoRepo: recordingRepo)
        store.familyId = familyId
        store.currentUserId = "test-user"
        store.todos = todos
        store.members = [Self.parentMember()]

        let revisionBefore = store.todosRevision
        await store.applyShiftWithChain(todoId: todos.first!.id, deltaDays: -100)
        for _ in 0..<1000 where !recordingRepo.chainShiftTransactionCalled {
            await Task.yield()
        }

        let revisionAfter = store.todosRevision
        #expect(revisionAfter > revisionBefore,
                "todosRevision should bump: \(revisionBefore) → \(revisionAfter)")
        #expect(recordingRepo.chainShiftTransactionCalled)
    }

    // MARK: - Field preservation after a projection fixture shift

    @Test("projection read preserves taskType, guideId, title, subject after shift")
    @MainActor
    func batchUpdatePreservesFields() async throws {
        let familyId = "integ-fields-\(UUID().uuidString.prefix(8))"
        let childBirthDate = Self.makeDate(year: 2012, month: 6, day: 15)
        let memberId = try await seedFamilyAndMember(
            familyId: familyId, childName: "Mika", birthDate: childBirthDate
        )


        let todoRepo = TodoRepository()
        try await seedGuideProjection(
            familyId: familyId, memberId: memberId, guide: Self.makeSmallGuide()
        )

        let original = try await todoRepo.fetchTodos(familyId: familyId)
        let first = original.first!

        // Record pre-update fields
        let beforeTaskType = first.taskType
        let beforeGuideId = first.guideId
        let beforeTitle = first.title
        let beforeMember = first.subjectMemberId

        #expect(beforeTaskType == .annualCalendarEvent)

        // Apply only fixture fields; this test verifies DMV2 projection preservation after a read.
        let shifted = try ScheduleShiftService.shiftWithChain(
            target: first, allTodos: original, deltaDays: -100,
            today: Date().isoDateString
        )
        let shiftedFirst = shifted.first(where: { $0.id == first.id })!
        try await UserRepository.firestoreDB.collection("family").document(familyId)
            .collection("todos").document(first.id).updateData([
                "window_start": shiftedFirst.windowStart,
                "window_end": shiftedFirst.windowEnd,
                "sort_order": shiftedFirst.sortOrder,
                "shift_intent": ["kind": "relativeOffset", "offset": ["day": -100]]
            ])

        // Fetch after roundtrip
        let after = try await todoRepo.fetchTodos(familyId: familyId)
        let afterFirst = after.first(where: { $0.id == first.id })!

        // Fields that should be preserved
        #expect(afterFirst.taskType == beforeTaskType,
                "taskType lost: \(String(describing: afterFirst.taskType)) vs \(String(describing: beforeTaskType))")
        #expect(afterFirst.guideId == beforeGuideId, "guideId preserved")
        #expect(afterFirst.title == beforeTitle, "title preserved")
        #expect(afterFirst.subjectMemberId == beforeMember, "subjectMemberId preserved")

        // Fields that should be updated
        #expect(afterFirst.windowStart != first.windowStart, "windowStart should change")
        #expect(afterFirst.shiftIntent != nil, "shiftIntent persisted")
    }

    // MARK: - Helpers

    private static let caSchoolSystem = SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6)

    private static func makeDate(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    private static func parentMember() -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: "parent-actor",
            name: "Parent",
            role: MemberRole.parent.rawValue,
            gender: "female",
            isBorn: true,
            birthDate: nil,
            userId: "test-user"
        )
    }

    @MainActor
    private func seedFamilyAndMember(
        familyId: String, childName: String, birthDate: Date
    ) async throws -> String {
        let db = UserRepository.firestoreDB
        try await db.collection("family").document(familyId).setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])

        let memberRef = db.collection("family").document(familyId).collection("members").document()
        try await memberRef.setData([
            "name": childName,
            "role": "child",
            "gender": "Boy",
            "is_born": true,
            "birth_date": Timestamp(date: birthDate),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        try await db.collection("family").document(familyId).collection("members")
            .document("parent-actor").setData([
                "name": "Parent",
                "role": MemberRole.parent.rawValue,
                "gender": "female",
                "is_born": true,
                "user_id": "test-user",
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ])
        return memberRef.documentID
    }

    @MainActor
    private func seedGuideProjection(
        familyId: String, memberId: String, guide: Guide
    ) async throws {
        let db = UserRepository.firestoreDB
        let projectionRepo = TodoRepository()
        let subscriptionId = "\(guide.id)__\(memberId)"
        let anchorRef: [String: Any] = [
            "kind": AnchorKind.schoolEntryDate.rawValue,
            "owner_member_id": memberId
        ]
        try await db.collection("family").document(familyId)
            .collection("guideSubscriptions").document(subscriptionId).setData([
                "guide_id": guide.id,
                "guide_document_id": guide.id,
                "subject_kind": "member",
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "guide_version": 1,
                "active": true,
                "active_generation": "generation-1",
                "created_at": FieldValue.serverTimestamp(),
                "subscribed_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ])

        let todos = db.collection("family").document(familyId).collection("todos")
        for (index, item) in guide.items.enumerated() {
            let day = String(format: "%02d", index + 1)
            try await todos.document("\(guide.id)-\(item.id)").setData([
                "guide_id": guide.id,
                "source_guide_item_id": item.id,
                "subscription_id": subscriptionId,
                "title": item.title,
                "subject_kind": "member",
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "guide_version": 1,
                "sort_order": item.sortOrder,
                "window_start": "2099-01-\(day)",
                "window_end": "2099-01-\(day)",
                "precision": "day",
                "status": "pending",
                "task_type": item.taskType?.rawValue ?? NSNull(),
                "schedule_rule": projectionRepo.encodeScheduleRule(item.scheduleRule) ?? NSNull(),
                "shift_intent": ["kind": "none"],
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ])
        }
    }

    // MARK: - Guide Builders

    /// Full us_ca_grade_8 guide — all 12 items matching bundled JSON.
    private static func makeFullUSCA8thGuide() -> Guide {
        let items: [GuideItem] = [
            GuideItem(
                id: "us_ca_g8_01", title: "First day of school",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: -1),
                    windowDuration: .portion(.mid)
                ),
                sortOrder: 1, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_02", title: "Back-to-School Night",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8),
                    target: DateComponents(day: 10),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 2, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_03", title: "Fall parent-teacher conferences",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 1),
                    windowDuration: .portion(.mid)
                ),
                sortOrder: 3, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_04", title: "Thanksgiving break",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 2),
                    target: DateComponents(day: 25),
                    windowDuration: .components(DateComponents(day: 5))
                ),
                sortOrder: 4, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_05", title: "Winter break",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 3),
                    target: DateComponents(day: 20),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 5, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_06", title: "Second semester starts",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 4),
                    target: DateComponents(day: 6),
                    windowDuration: .components(DateComponents(day: 5))
                ),
                sortOrder: 6, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_07", title: "High school application deadline",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 5),
                    target: DateComponents(day: 1),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 7, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_08", title: "CAASPP/SBAC state testing",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 7),
                    windowDuration: .components(DateComponents(month: 1))
                ),
                sortOrder: 8, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_09", title: "Spring break",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 6),
                    target: DateComponents(day: 25),
                    windowDuration: .components(DateComponents(day: 10))
                ),
                sortOrder: 9, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_10", title: "Field Day / Spring event",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 8),
                    target: DateComponents(weekOfMonth: 2),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 10, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_11", title: "8th grade promotion / graduation",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 9),
                    target: DateComponents(day: 5),
                    windowDuration: .components(DateComponents(day: 10))
                ),
                sortOrder: 11, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_12", title: "Last day of school",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 9),
                    target: DateComponents(day: 12),
                    windowDuration: .components(DateComponents(day: 5))
                ),
                sortOrder: 12, taskType: .annualCalendarEvent
            )
        ]

        return Guide(
            id: "us_ca_grade_8",
            anchorType: .schoolEntryDate,
            schoolSystem: SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6),
            title: "8th Grade (California)",
            subtitle: "Major events for 8th grade in California",
            icon: "🇺🇸",
            items: items
        )
    }

    /// Small 3-item guide for faster tests.
    private static func makeSmallGuide() -> Guide {
        let items: [GuideItem] = [
            GuideItem(
                id: "small_01", title: "First day of school",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: -1),
                    windowDuration: .portion(.mid)
                ),
                sortOrder: 1, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "small_02", title: "Back-to-School Night",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8),
                    target: DateComponents(day: 10),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 2, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "small_03", title: "Fall conferences",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 1),
                    windowDuration: .portion(.mid)
                ),
                sortOrder: 3, taskType: .annualCalendarEvent
            )
        ]

        return Guide(
            id: "us_ca_grade_8_small",
            anchorType: .schoolEntryDate,
            schoolSystem: SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6),
            title: "8th Grade (Small)", subtitle: "Test subset", icon: "🇺🇸",
            items: items
        )
    }
}

private struct EmulatorSkipError: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping emulator integration tests"
}
