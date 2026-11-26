import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — shift execution")
struct ScheduleEditShiftExecutionTests {
    @Test("custom schedule edit rejects unsupported selected time before save", ProcessWideStateSerialized())
    @MainActor func customScheduleEditRejectsUnsupportedTimeBeforeSave() async throws {
        let target = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.sheetStep = .datePicker
        vm.selectedDate = try makeDate(year: 2026, month: 6, day: 3, hour: 9, minute: 30)
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("custom validation", timeout: 60) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.errorMessage?.contains("Unsupported fields: hour, minute") == true)
        #expect(vm.isDismissed == false)
        #expect(vm.sheetStep == .datePicker)
        #expect(!repo.batchUpdateCalled)
        #expect(store.todos.first?.windowStart == "2026-06-01")
    }

    /// Regression: while the reschedule sheet was open, a Firestore listener
    /// updated `store.todos` so the underlying windowStart moved from A to A'.
    /// executeShift must rebase the stepper delta onto the LIVE windowStart,
    /// so the user's "+2 days" intent produces A' + 2 (not A + 2, which would
    /// silently undo the concurrent update).
    @Test("executeShift rebases stepper delta on live store snapshot", ProcessWideStateSerialized())
    @MainActor func executeShiftUsesLiveLookupNotStaleSnapshot() async throws {
        // Seed store with todo A at 2026-06-01 (guide todo — solo shift requires guideId)
        let snapshot = makeScheduleEditTodo(guideId: "guide-1", windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [snapshot]
        let today = Date().isoDateString

        // Sheet opens with snapshot A
        let vm = ScheduleEditViewModel(todo: snapshot, store: store, now: fixedNow("2026-06-01"))

        // Firestore listener pushes A' (A shifted by +1 day) while sheet is open
        var aPrime = snapshot
        aPrime.windowStart = "2026-06-02"
        aPrime.windowEnd = "2026-06-08"
        store.todos = [aPrime]
        var committed = aPrime
        committed.windowStart = "2026-06-04"
        committed.windowEnd = "2026-06-10"
        committed.title = "Committed shift"
        repo.chainShiftTransactionResult = [committed]

        // User picks "+2 days" via stepper and confirms with .soloRelative
        vm.adjustDays(2)
        await vm.executeShift(mode: .soloRelative)

        // Expected final: A' + 2 = 2026-06-04 (not A + 2 = 2026-06-03)
        #expect(store.todos.first?.windowStart == "2026-06-04")
        #expect(vm.isDismissed == true)
        try await waitForRepositoryCompletion("live shift persistence", timeout: 60) {
            repo.chainShiftTransactionCalled
                && store.lastError == nil
                && store.todos.first?.title == "Committed shift"
        }
        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(repo.capturedChainShiftTargetTodoId == snapshot.id)
        #expect(repo.capturedChainShiftAffectedTodoIds == [snapshot.id])
        #expect(repo.capturedChainShiftOffset?.day == 2)
        #expect(repo.capturedActorMemberId == "parent-1")
        #expect(repo.capturedExpectedUpdatedAtByTodoId == [:])
    }

    @Test("executeShift persists an interval violation", ProcessWideStateSerialized())
    @MainActor func executeShiftPersistsIntervalViolation() async {
        let previous = makeScheduleEditTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeScheduleEditTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var committed = target
        committed.windowStart = "2026-05-18"
        committed.windowEnd = "2026-05-18"
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = [committed]
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [previous, target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-05-01"))
        vm.adjustDays(-14)
        await vm.executeShift(mode: .soloRelative)

        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-05-18")
        #expect(repo.chainShiftTransactionCalled)
        #expect(vm.isDismissed == true)
        #expect(vm.errorMessage == nil)
    }

    @Test("executeShift with chain persists an interval violation", ProcessWideStateSerialized())
    @MainActor func executeShiftWithChainPersistsIntervalViolation() async {
        let previous = makeScheduleEditTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeScheduleEditTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var committed = target
        committed.windowStart = "2026-05-18"
        committed.windowEnd = "2026-05-18"
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = [committed]
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [previous, target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-05-01"))
        vm.sheetStep = .shiftModeSelect
        vm.adjustDays(-14)
        await vm.executeShift(mode: .withChain)

        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-05-18")
        #expect(repo.chainShiftTransactionCalled)
        #expect(vm.isDismissed == true)
        #expect(vm.errorMessage == nil)
    }

    @Test("guide schedule edit rejects unsupported selected time before repository write", ProcessWideStateSerialized())
    @MainActor func guideScheduleEditRejectsUnsupportedTimeBeforeRepositoryWrite() async throws {
        let target = makeScheduleEditTodo(
            guideId: "guide-1",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-06-01"))
        vm.sheetStep = .shiftModeSelect
        vm.selectedShiftMode = .soloRelative
        vm.selectedDate = try makeDate(year: 2026, month: 6, day: 3, hour: 9, minute: 30)
        await vm.executeShift(mode: .soloRelative)
        try await waitForRepositoryCompletion("guide validation", timeout: 60) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.errorMessage?.contains("Unsupported fields: hour, minute") == true)
        #expect(vm.isDismissed == false)
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(!repo.batchUpdateCalled)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos.first?.windowStart == "2026-06-01")
    }

    @Test("view model shift can drive coordinator reschedule without duplicate notifications", ProcessWideStateSerialized())
    @MainActor func shiftedTodoReschedulesCoordinatorWithoutDuplicateNotifications() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let today = Date().isoDateString
        let tomorrow = try ScheduleShiftService.addDays(1, to: today)
        let target = makeScheduleEditTodo(
            id: "briefing-target",
            windowStart: tomorrow,
            windowEnd: tomorrow,
            taskType: .annualCalendarEvent
        )
        let repo = MockTodoRepository()
        var committed = try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: -1),
            today: today
        )
        committed[0].title = "Committed shift"
        repo.chainShiftTransactionResult = committed
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.selectedDate = Date.fromISODateString(today)
        await vm.executeShift(mode: .soloRelative)

        let mockCenter = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mockCenter)
        coordinator.todos = store.todos
        let generation = coordinator.rescheduleGeneration
        coordinator.rescheduleOnForeground()
        try await coordinator.waitForRescheduleForTesting(after: generation)
        try await waitForRepositoryCompletion("coordinator shift persistence", timeout: 60) {
            repo.chainShiftTransactionCalled
                && store.lastError == nil
                && store.todos.first?.title == "Committed shift"
        }

        #expect(Set(mockCenter.addedIdentifiers).count == mockCenter.addedIdentifiers.count)
        #expect(store.todos.first?.windowStart == today)
        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(repo.capturedChainShiftTargetTodoId == target.id)
        #expect(repo.capturedChainShiftAffectedTodoIds == [target.id])
        #expect(repo.capturedChainShiftOffset?.day == -1)
        #expect(repo.capturedActorMemberId == "parent-1")
        #expect(repo.capturedExpectedUpdatedAtByTodoId == [:])
    }

    @Test("solo pinned shift persists a pinned intent and shows the shifted window optimistically", ProcessWideStateSerialized())
    @MainActor func soloPinnedShiftPersistsPinnedIntentAndOptimisticWindow() async throws {
        let target = makeScheduleEditTodo(guideId: "guide-1", windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]
        var optimistic: Todo?
        repo.chainShiftHandler = {
            optimistic = store.todos.first { $0.id == target.id }
            var committed = target
            committed.windowStart = "2026-06-04"
            committed.windowEnd = "2026-06-10"
            committed.shiftIntent = .pinned(start: "2026-06-04", end: "2026-06-10", precision: .week)
            return [committed]
        }

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-06-01"))
        vm.sheetStep = .shiftModeSelect
        vm.selectedShiftMode = .soloPinned
        vm.adjustDays(3)
        await vm.executeShift(mode: .soloPinned)

        let row = try #require(optimistic, "the optimistic row must exist while the transaction is in flight")
        #expect(row.windowStart == "2026-06-04")
        #expect(row.windowEnd == "2026-06-10")
        #expect(row.shiftIntent == .pinned(start: "2026-06-04", end: "2026-06-10", precision: .week))
        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.capturedChainShiftMode == .soloPinned)
        #expect(repo.capturedChainShiftOffset?.day == 3)
        #expect(vm.isDismissed)
        #expect(store.todos.first?.windowStart == "2026-06-04")
    }

    /// A custom Todo that exists only as its queued create operation is rendered from
    /// `mergedTodos`, so it carries no committed revision. A shift must stop with the
    /// still-saving message the toggle and lifecycle paths already use, never build a
    /// chain payload with an empty revision map.
    @Test("shift on a custom Todo projected from its create operation reports still-saving", ProcessWideStateSerialized())
    @MainActor func customShiftOnProjectedCreateReportsStillSaving() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        store.familyId = "fam-1"
        seedActor(in: store)
        let operation = makeProjectedCustomTodoCreateOperation()
        store.mutationOperations = [operation]
        let projected = store.mergedTodos(authoritativeTodos: [], operations: [operation])
        store.todos = projected
        let row = try #require(projected.first)
        #expect(row.updatedAt == nil)

        await store.applyCustomShift(todoId: row.id, newStartDate: "2026-12-01")

        #expect(store.lastError == FamilyDataStore.customTodoStillSavingMessage)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos.first?.windowStart == "2026-11-01")
    }

    /// The reported tap: a committed custom Todo gets +1 month from the Confirm button.
    @Test("confirm applies a one month shift to a committed custom Todo", ProcessWideStateSerialized())
    @MainActor func confirmAppliesOneMonthShiftToCommittedCustomTodo() async throws {
        let target = makeCommittedCustomTodo()
        var committed = target
        committed.windowStart = "2026-12-01"
        committed.windowEnd = "2026-12-10"
        committed.shiftIntent = .pinned(start: "2026-12-01", end: "2026-12-10", precision: .monthPortion)
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = [committed]
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-11-01"))
        vm.adjustMonths(1)
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("custom month shift", timeout: 60) {
            repo.chainShiftTransactionCalled && !vm.isLoading
        }

        #expect(vm.errorMessage == nil)
        #expect(vm.isDismissed)
        #expect(store.lastError == nil)
        #expect(store.todos.first?.windowStart == "2026-12-01")
        #expect(store.todos.first?.windowEnd == "2026-12-10")
        #expect(repo.capturedChainShiftOffset?.day == 30)
        #expect(repo.capturedExpectedUpdatedAtByTodoId.keys.contains(target.id))
    }

}

@MainActor
private func makeProjectedCustomTodoCreateOperation() -> TodoMutationOperation {
    let payload = TodoCustomTodoCreatePayload(
        title: "meet my brother",
        memberIds: [],
        subjectKind: .family,
        guideId: nil,
        windowStart: "2026-11-01",
        windowEnd: "2026-11-10",
        precision: .monthPortion,
        dueAt: nil,
        actorMemberId: "parent-1",
        selection: TodoDateSelection(kind: .month, year: 2026, month: 11, portion: .early),
        today: Date().isoDateString,
        firstWeekday: 1
    )
    return TodoMutationOperation(
        id: "operation-projected-custom",
        familyId: "fam-1",
        actorUID: "user-1",
        payload: .customTodoCreate(payload),
        createdAt: Date(timeIntervalSince1970: 1_700_000_000)
    ).withServerState(
        state: .acknowledged,
        attemptCount: 1,
        lastErrorCode: nil,
        updatedAt: Date(timeIntervalSince1970: 1_700_000_001)
    )
}

private func makeCommittedCustomTodo() -> Todo {
    Todo(
        id: "custom-meet-brother",
        title: "meet my brother",
        subjectKindOverride: .family,
        sortOrder: 1,
        windowStart: "2026-11-01",
        windowEnd: "2026-11-10",
        precision: .monthPortion,
        dueAt: nil,
        memo: nil,
        status: .pending,
        updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
        completedAt: nil,
        taskType: nil,
        createdAt: Date(timeIntervalSince1970: 1_699_000_000)
    )
}
