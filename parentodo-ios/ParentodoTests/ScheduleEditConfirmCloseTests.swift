import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — confirm saves once and closes")
struct ScheduleEditConfirmCloseTests {
    private let today = "2026-11-12"

    @Test("Confirm applies the previewed window and closes after the save")
    @MainActor func confirmAppliesPreviewedWindowOnce() async throws {
        let original = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let committed = try ScheduleShiftService.shiftCustomTodo(
            target: original,
            newStartDate: "2026-11-17"
        )
        var writes = 0
        let repo = MockTodoRepository()
        repo.chainShiftHandler = {
            writes += 1
            return [committed]
        }
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.adjustDays(2)
        let previewStart = vm.shiftedStartDate?.isoDateString
        let previewEnd = vm.shiftedEndDate?.isoDateString

        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("custom shift save", timeout: 60) {
            vm.isDismissed && store.todos.first?.windowStart == "2026-11-17"
        }

        #expect(previewStart == "2026-11-17")
        #expect(previewEnd == "2026-11-23")
        #expect(store.todos.first?.windowStart == previewStart)
        #expect(store.todos.first?.windowEnd == previewEnd)
        #expect(writes == 1)
        #expect(vm.errorMessage == nil)
        #expect(vm.isLoading == false)
    }

    @Test("a second Confirm during the save writes nothing")
    @MainActor func secondConfirmDuringSaveIsIgnored() async throws {
        let original = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let committed = try ScheduleShiftService.shiftCustomTodo(
            target: original,
            newStartDate: "2026-11-17"
        )
        var writes = 0
        let gate = WriteGate<[Todo]>()
        let repo = MockTodoRepository()
        repo.chainShiftHandler = {
            writes += 1
            return try await gate.run()
        }
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.adjustDays(2)
        vm.confirmDateSelection()
        await gate.waitUntilStarted()

        #expect(vm.isApplying)
        #expect(vm.isDismissed == false)
        let second = Task { await vm.executeCustomShift() }
        gate.succeed([committed])
        try await waitForRepositoryCompletion("dismiss after save", timeout: 60) {
            vm.isDismissed && !vm.isLoading
        }
        await second.value

        #expect(writes == 1)
        #expect(vm.errorMessage == nil)
    }

    @Test("a failed save keeps the sheet open with the error and allows a retry")
    @MainActor func failedSaveStaysVisibleAndRetries() async throws {
        let original = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let committed = try ScheduleShiftService.shiftCustomTodo(
            target: original,
            newStartDate: "2026-11-17"
        )
        let failure = NSError(
            domain: "ScheduleEditConfirmCloseTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "The save failed."]
        )
        var writes = 0
        let repo = MockTodoRepository()
        repo.chainShiftHandler = {
            writes += 1
            throw failure
        }
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.adjustDays(2)
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("failure surfaced", timeout: 60) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.isDismissed == false)
        #expect(vm.errorMessage == "The save failed.")
        #expect(vm.isApplying == false)
        #expect(store.todos == [original])

        repo.chainShiftHandler = {
            writes += 1
            return [committed]
        }
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("retry dismisses", timeout: 60) {
            vm.isDismissed
        }

        #expect(writes == 2)
        #expect(vm.errorMessage == nil)
        #expect(store.todos.first?.windowStart == "2026-11-17")
    }
}

@MainActor
private final class WriteGate<Value: Sendable> {
    private var continuations: [CheckedContinuation<Value, Error>] = []
    private var started: CheckedContinuation<Void, Never>?
    private var value: Value?

    func run() async throws -> Value {
        if let value { return value }
        return try await withCheckedThrowingContinuation { continuation in
            continuations.append(continuation)
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if !continuations.isEmpty { return }
        await withCheckedContinuation { started = $0 }
    }

    func succeed(_ value: Value) {
        self.value = value
        continuations.forEach { $0.resume(returning: value) }
        continuations = []
    }
}
