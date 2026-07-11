import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable type_body_length

// MARK: - ScheduleEditViewModel Tests

private enum ScheduleEditTestWaitFailure: Error, CustomStringConvertible {
    case timeout(String)
    case cancelled(String)
    case invalidDate(String)

    var description: String {
        switch self {
        case .timeout(let operation):
            return "Timed out waiting for \(operation) to complete."
        case .cancelled(let operation):
            return "Cancelled while waiting for \(operation) to complete."
        case .invalidDate(let date):
            return "Could not construct date fixture \(date)."
        }
    }
}
@Suite("ScheduleEditViewModel")
struct ScheduleEditViewModelTests {

    // MARK: - Helpers

    @MainActor
    private func makeVM(
        guideId: String? = "guide-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07"
    ) -> ScheduleEditViewModel {
        let todo = makeTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        let store = FamilyDataStore()
        store.todos = [todo]
        return ScheduleEditViewModel(todo: todo, store: store)
    }

    private func makeTodo(
        guideId: String? = "guide-1",
        subscriptionId: String? = "sub-1",
        id: String = "todo-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        sortOrder: Int = 1,
        minIntervalFromPrevious: DateComponents? = nil,
        taskType: TaskType? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            subscriptionId: guideId == nil ? nil : subscriptionId,
            title: "예방접종",
            scheduleRule: guideId == nil ? nil : ScheduleRule(
                distance: DateComponents(day: sortOrder),
                minIntervalFromPrevious: minIntervalFromPrevious
            ),
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: taskType,
            createdAt: nil
        )
    }

    private func localizedDirection(forward: Bool) -> String {
        AppStrings.localized(
            forward ? "schedule.shift.direction.forward" : "schedule.shift.direction.backward",
            defaultValue: forward ? "later" : "earlier"
        )
    }

    private func localizedPeriod(days absDays: Int) -> String {
        if absDays == 0 { return "" }
        if absDays < 7 {
            let key = absDays == 1 ? "schedule.period.day" : "schedule.period.days"
            let fallback = absDays == 1 ? "%d day" : "%d days"
            return String(format: AppStrings.localized(key, defaultValue: fallback), absDays)
        }

        let weeks = absDays / 7
        let remainDays = absDays % 7
        let weekKey = weeks == 1 ? "schedule.period.week" : "schedule.period.weeks"
        let weekFallback = weeks == 1 ? "%d week" : "%d weeks"
        let weekText = String(format: AppStrings.localized(weekKey, defaultValue: weekFallback), weeks)

        guard remainDays > 0 else { return weekText }

        let dayKey = remainDays == 1 ? "schedule.period.day" : "schedule.period.days"
        let dayFallback = remainDays == 1 ? "%d day" : "%d days"
        let dayText = String(format: AppStrings.localized(dayKey, defaultValue: dayFallback), remainDays)
        return "\(weekText) \(dayText)"
    }

    private func localizedShiftConfirmText(title: String, period: String, direction: String) -> String {
        String(
            format: AppStrings.localized(
                "schedule.shift.confirm",
                defaultValue: "\"%@\" will move %@ %@.\nMove following todos too?"
            ),
            title,
            period,
            direction
        )
    }

    // MARK: - Initial State

    @Test("initial state has zero shifts and stepperSelect step")
    @MainActor func initialState() {
        let vm = makeVM()
        #expect(vm.sheetStep == .stepperSelect)
        #expect(vm.shiftDays == 0)
        #expect(vm.shiftWeeks == 0)
        #expect(vm.shiftMonths == 0)
        #expect(vm.selectedDate == nil)
        #expect(vm.isLoading == false)
        #expect(vm.isDismissed == false)
        #expect(vm.hasStepperChanges == false)
        #expect(vm.totalDeltaDays == 0)
    }

    // MARK: - isGuideTodo

    @Test("isGuideTodo returns true for guide-based todo")
    @MainActor func isGuideTodoTrue() {
        let vm = makeVM(guideId: "guide-1")
        #expect(vm.isGuideTodo == true)
    }

    @Test("isGuideTodo returns false for custom todo")
    @MainActor func isGuideTodoFalse() {
        let vm = makeVM(guideId: nil)
        #expect(vm.isGuideTodo == false)
    }

    // MARK: - Stepper Adjustments

    @Test("adjustDays updates shiftDays and clears selectedDate")
    @MainActor func adjustDays() {
        let vm = makeVM()
        vm.selectedDate = Date()
        vm.adjustDays(3)
        #expect(vm.shiftDays == 3)
        #expect(vm.selectedDate == nil)
        #expect(vm.hasStepperChanges == true)
    }

    @Test("adjustWeeks updates shiftWeeks")
    @MainActor func adjustWeeks() {
        let vm = makeVM()
        vm.adjustWeeks(2)
        #expect(vm.shiftWeeks == 2)
        #expect(vm.totalDeltaDays == 14)
    }

    @Test("adjustMonths updates shiftMonths")
    @MainActor func adjustMonths() {
        let vm = makeVM()
        vm.adjustMonths(1)
        #expect(vm.shiftMonths == 1)
        #expect(vm.hasStepperChanges == true)
    }

    @Test("negative adjustments work")
    @MainActor func negativeAdjustments() {
        let vm = makeVM()
        vm.adjustDays(-5)
        #expect(vm.shiftDays == -5)
        #expect(vm.totalDeltaDays == -5)
    }

    @Test("combined adjustments accumulate")
    @MainActor func combinedAdjustments() {
        let vm = makeVM()
        vm.adjustWeeks(1)
        vm.adjustDays(3)
        #expect(vm.totalDeltaDays == 10) // 7 + 3
    }

    // MARK: - resetShift

    @Test("resetShift clears all stepper values and selectedDate")
    @MainActor func resetShift() {
        let vm = makeVM()
        vm.adjustDays(5)
        vm.adjustWeeks(2)
        vm.adjustMonths(1)
        vm.selectedDate = Date()

        vm.resetShift()

        #expect(vm.shiftDays == 0)
        #expect(vm.shiftWeeks == 0)
        #expect(vm.shiftMonths == 0)
        #expect(vm.selectedDate == nil)
        #expect(vm.hasStepperChanges == false)
    }

    // MARK: - Date Formatting

    @Test("formattedCurrentStart returns formatted date")
    @MainActor func formattedCurrentStart() {
        let vm = makeVM(windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let formatted = vm.formattedCurrentStart
        #expect(!formatted.isEmpty)
    }

    @Test("formattedShiftedStart reflects adjustment")
    @MainActor func formattedShiftedStart() {
        let vm = makeVM(windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let before = vm.formattedShiftedStart
        vm.adjustDays(7)
        let after = vm.formattedShiftedStart
        #expect(before != after)
    }

    // MARK: - deltaDescription

    @Test("deltaDescription for days")
    @MainActor func deltaDescriptionDays() {
        let vm = makeVM()
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 3)))
        #expect(vm.deltaDescription.contains(localizedDirection(forward: true)))
    }

    @Test("deltaDescription for negative days")
    @MainActor func deltaDescriptionNegativeDays() {
        let vm = makeVM()
        vm.adjustDays(-2)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 2)))
        #expect(vm.deltaDescription.contains(localizedDirection(forward: false)))
    }

    @Test("deltaDescription for 1 day uses localized singular day")
    @MainActor func deltaDescriptionOneDay() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 1)))
    }

    @Test("deltaDescription for weeks")
    @MainActor func deltaDescriptionWeeks() {
        let vm = makeVM()
        vm.adjustWeeks(2)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 14)))
    }

    @Test("deltaDescription for weeks + days")
    @MainActor func deltaDescriptionWeeksAndDays() {
        let vm = makeVM()
        vm.adjustWeeks(1)
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 10)))
    }

    @Test("deltaDescription empty when no changes")
    @MainActor func deltaDescriptionEmpty() {
        let vm = makeVM()
        #expect(vm.deltaDescription == "")
    }

    // MARK: - shiftPeriodText / shiftDirectionText

    @Test("shiftPeriodText and shiftDirectionText")
    @MainActor func shiftPeriodAndDirection() {
        let vm = makeVM()

        // No delta
        #expect(vm.shiftPeriodText == "")

        // Set selectedDate to 7 days later
        guard let currentStartDate = vm.currentStartDate,
              let futureDate = Calendar.current.date(byAdding: .day, value: 7, to: currentStartDate) else {
            Issue.record("Expected a valid current start date")
            return
        }
        vm.selectedDate = futureDate
        #expect(vm.shiftPeriodText == localizedPeriod(days: 7))
        #expect(vm.shiftDirectionText == localizedDirection(forward: true))
    }

    // MARK: - openDatePicker

    @Test("openDatePicker switches to datePicker step and sets initial date")
    @MainActor func openDatePicker() {
        let vm = makeVM()
        vm.openDatePicker()
        #expect(vm.sheetStep == .datePicker)
        #expect(vm.selectedDate != nil)
    }

    // MARK: - confirmDateSelection

    @Test("confirmDateSelection dismisses when delta is zero")
    @MainActor func confirmDateSelectionZeroDelta() {
        let vm = makeVM()
        vm.confirmDateSelection()
        #expect(vm.isDismissed == true)
    }
    @Test("delta uses exact Gregorian civil days across month and leap boundaries")
    @MainActor func deltaUsesCivilDateBoundaries() {
        let monthBoundary = makeVM(windowStart: "2026-01-31", windowEnd: "2026-02-01")
        monthBoundary.selectedDate = Date.fromISODateString("2026-02-02")
        #expect(monthBoundary.deltaDays == 2)

        let leapBoundary = makeVM(windowStart: "2024-02-28", windowEnd: "2024-03-01")
        leapBoundary.selectedDate = Date.fromISODateString("2024-03-01")
        #expect(leapBoundary.deltaDays == 2)
    }

    @Test("malformed civil date keeps the sheet open with a concrete error")
    @MainActor func malformedCivilDateKeepsSheetOpen() {
        let vm = makeVM(windowStart: "2026-02-30", windowEnd: "2026-03-01")
        vm.confirmDateSelection()
        #expect(vm.isDismissed == false)
        #expect(vm.errorMessage?.contains("date-only Gregorian") == true)
        #expect(vm.errorMessage?.contains("2026-02-30") == true)
    }

    @Test("reversed civil date remains a valid negative delta")
    @MainActor func reversedCivilDateIsNegativeDelta() {
        let vm = makeVM(windowStart: "2026-03-01", windowEnd: "2026-03-07")
        vm.selectedDate = Date.fromISODateString("2026-02-27")
        #expect(vm.deltaDays == -2)
    }

    @Test("confirmDateSelection goes to shiftModeSelect for guide todo")
    @MainActor func confirmDateSelectionGuideTodo() {
        let vm = makeVM(guideId: "guide-1")
        vm.adjustDays(3)
        vm.confirmDateSelection()
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(vm.isDismissed == false)
    }

    @Test("confirmDateSelection blocks min interval violation before mode selection and repository write")
    @MainActor func confirmDateSelectionBlocksMinIntervalBeforeSave() async throws {
        let previous = makeTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [previous, target]

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.adjustDays(-14)
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("interval validation", timeout: 10) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.errorMessage?.contains("Earliest allowed date is 2026-05-29") == true)
        #expect(vm.sheetStep == .stepperSelect)
        #expect(vm.isDismissed == false)
        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-06-01")
        #expect(!repo.batchUpdateCalled)
        #expect(!repo.chainShiftTransactionCalled)
    }

    @Test("confirmDateSelection executes immediately for custom todo")
    @MainActor func confirmDateSelectionCustomTodo() async throws {
        let target = makeTodo(guideId: nil)
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = [
            try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: "2026-06-04")
        ]
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.adjustDays(3)
        vm.confirmDateSelection()

        try await waitForRepositoryCompletion("custom shift persistence", timeout: 10) {
            repo.chainShiftTransactionCalled && !vm.isLoading
        }

        #expect(store.todos.first?.windowStart == "2026-06-04")
        #expect(store.todos.first?.windowEnd == "2026-06-10")
        #expect(repo.chainShiftTransactionCalled)
        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
        #expect(vm.isDismissed == true)
    }

    @Test("custom schedule edit rejects unsupported selected time before save")
    @MainActor func customScheduleEditRejectsUnsupportedTimeBeforeSave() async throws {
        let target = makeTodo(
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
        try await waitForRepositoryCompletion("custom validation", timeout: 10) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.errorMessage?.contains("Unsupported fields: hour, minute") == true)
        #expect(vm.isDismissed == false)
        #expect(vm.sheetStep == .datePicker)
        #expect(!repo.batchUpdateCalled)
        #expect(store.todos.first?.windowStart == "2026-06-01")
    }

    // MARK: - shiftConfirmText

    @Test("shiftConfirmText includes todo title and direction")
    @MainActor func shiftConfirmText() {
        let vm = makeVM()
        vm.adjustDays(7)
        let text = vm.shiftConfirmText
        #expect(text.contains("예방접종"))
        #expect(text.contains(localizedDirection(forward: true)))
        #expect(text == localizedShiftConfirmText(
            title: "예방접종",
            period: localizedPeriod(days: 7),
            direction: localizedDirection(forward: true)
        ))
    }

    // MARK: - Localized Confirmation Template

    @Test("shiftConfirmText uses localized confirmation template")
    @MainActor func localizedConfirmTemplate() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.shiftConfirmText == localizedShiftConfirmText(
            title: "예방접종",
            period: localizedPeriod(days: 1),
            direction: localizedDirection(forward: true)
        ))
    }

    // MARK: - Live Snapshot Regression (Critical #2 — stale Todo double-shift)

    /// Regression: while the reschedule sheet was open, a Firestore listener
    /// updated `store.todos` so the underlying windowStart moved from A to A'.
    /// executeShift must rebase the stepper delta onto the LIVE windowStart,
    /// so the user's "+2 days" intent produces A' + 2 (not A + 2, which would
    /// silently undo the concurrent update).
    @Test("executeShift rebases stepper delta on live store snapshot")
    @MainActor func executeShiftUsesLiveLookupNotStaleSnapshot() async throws {
        // Seed store with todo A at 2026-06-01 (guide todo — solo shift requires guideId)
        let snapshot = makeTodo(guideId: "guide-1", windowStart: "2026-06-01", windowEnd: "2026-06-07")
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
        let vm = ScheduleEditViewModel(todo: snapshot, store: store)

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
        try await waitForRepositoryCompletion("live shift persistence", timeout: 10) {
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

    @Test("executeShift surfaces interval validator errors and does not persist")
    @MainActor func executeShiftBlocksValidatorViolationBeforeSave() async {
        let previous = makeTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [previous, target]

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.adjustDays(-14)
        await vm.executeShift(mode: .soloRelative)

        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-06-01")
        #expect(!repo.batchUpdateCalled)
        #expect(vm.isDismissed == false)
        #expect(vm.errorMessage?.contains("Earliest allowed date is 2026-05-29") == true)
    }

    @Test("executeShift with chain surfaces interval validator errors and does not persist")
    @MainActor func executeShiftWithChainBlocksValidatorViolationBeforeSave() async {
        let previous = makeTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [previous, target]

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.sheetStep = .shiftModeSelect
        vm.adjustDays(-14)
        await vm.executeShift(mode: .withChain)

        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-06-01")
        #expect(!repo.batchUpdateCalled)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(vm.isDismissed == false)
        #expect(vm.errorMessage?.contains("Earliest allowed date is 2026-05-29") == true)
    }

    @Test("guide schedule edit rejects unsupported selected time before repository write")
    @MainActor func guideScheduleEditRejectsUnsupportedTimeBeforeRepositoryWrite() async throws {
        let target = makeTodo(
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

        let vm = ScheduleEditViewModel(todo: target, store: store)
        vm.sheetStep = .shiftModeSelect
        vm.selectedShiftMode = .soloRelative
        vm.selectedDate = try makeDate(year: 2026, month: 6, day: 3, hour: 9, minute: 30)
        await vm.executeShift(mode: .soloRelative)
        try await waitForRepositoryCompletion("guide validation", timeout: 10) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.errorMessage?.contains("Unsupported fields: hour, minute") == true)
        #expect(vm.isDismissed == false)
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(!repo.batchUpdateCalled)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos.first?.windowStart == "2026-06-01")
    }

    @Test("view model shift can drive coordinator reschedule without duplicate notifications")
    @MainActor func shiftedTodoReschedulesCoordinatorWithoutDuplicateNotifications() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let today = Date().isoDateString
        let tomorrow = try ScheduleShiftService.addDays(1, to: today)
        let target = makeTodo(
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
        try await waitForRepositoryCompletion("coordinator shift persistence", timeout: 10) {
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

    @MainActor
    private func seedActor(in store: FamilyDataStore) {
        store.familyId = "fam-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: "parent",
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
    }

    @MainActor
    private func waitForRepositoryCompletion(
        _ operation: String,
        timeout: Int,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(timeout))
        while clock.now < deadline {
            do {
                try Task.checkCancellation()
            } catch {
                throw ScheduleEditTestWaitFailure.cancelled(operation)
            }
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw ScheduleEditTestWaitFailure.timeout(operation)
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0
    ) throws -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        guard let date = ScheduleResolver.gregorianCalendar.date(from: components) else {
            throw ScheduleEditTestWaitFailure.invalidDate("\(year)-\(month)-\(day)")
        }
        return date
    }
}

// swiftlint:enable type_body_length
