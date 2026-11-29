import SwiftUI
import Testing
import UIKit
@testable import Parentodo

/// SR-032 (Q-01): the day picker starts at today, except that the edit of an overdue day Todo also
/// offers its stored day, so the real graphical picker shows the day the save keeps. Another past
/// day can then be picked, and the save refuses it (SR-074).
@Suite("NewEdit date picker keeps the stored day", .serialized) @MainActor
struct NewEditDatePickerStoredDayTests {
    /// The host zone, because the edit prefill parses the stored day in the process time zone.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    private func day(_ value: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: value, hour: 12))!
    }

    @Test func showingThePickerAndSavingKeepsTheStoredPastDay() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository())
        store.familyId = "test-family"
        store.currentUserId = "user-1"
        let now = day(20)
        store.clock = { now }
        store.members = [
            FamilyMemberInfo(
                id: "parent-1", name: "Parent", role: "parent", gender: "female",
                isBorn: true, birthDate: nil, userId: "user-1"
            )
        ]
        let stored = DateSelection.resolve(
            chip: .month(year: 2026, month: 11),
            portion: .specificDate,
            selectedDate: day(5),
            calendar: calendar,
            today: now
        )
        let todo = Todo(
            id: "todo-1", guideId: nil, title: "Overdue Todo",
            subjectKindOverride: .family, subjectMemberIdOverride: nil, sortOrder: 1,
            windowStart: stored.windowStart, windowEnd: stored.windowEnd,
            precision: stored.precision, dueAt: stored.dueAt, memo: nil,
            status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: now, calendar: calendar)
        vm.selectPortion(.specificDate)
        let range = try #require(vm.datePickerRange)
        #expect(vm.showCalendarPicker)
        #expect(range.lowerBound == calendar.startOfDay(for: day(5)))

        let controller = UIHostingController(rootView: NewEditDateTimeSection(viewModel: vm).environment(store))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        for _ in 0..<20 {
            await Task.yield()
            controller.view.layoutIfNeeded()
        }
        let picker = findDatePicker(in: controller.view)
        print("DATE-PICKER-PROBE shown=\(picker != nil) pickerDate=\(picker.map { $0.date.isoDateString(in: calendar.timeZone) } ?? "none") selected=\(vm.selectedDate.map { $0.isoDateString(in: calendar.timeZone) } ?? "nil")")
        #expect(picker != nil)

        let result = await vm.validateAndSave()
        window.isHidden = true

        #expect(result == .success)
        #expect(vm.selectedDate?.isoDateString(in: calendar.timeZone) == "2026-11-05")
        #expect(repo.capturedTodoDetails?.window?.start == stored.windowStart)
        #expect(repo.capturedTodoDetails?.window?.end == stored.windowEnd)
    }

    @Test func thePickerShowsTheStoredPastDay() async throws {
        let (vm, store, _) = overdueDayEdit()
        vm.selectPortion(.specificDate)
        let range = try #require(vm.datePickerRange)
        #expect(range.lowerBound == calendar.startOfDay(for: day(5)))

        let (picker, window) = await hostPicker(vm, store)
        window.isHidden = true
        #expect(picker?.date.isoDateString(in: calendar.timeZone) == "2026-11-05")
    }

    @Test func pickingAnotherPastDayInTheEditIsRefusedOnSave() async throws {
        let (vm, _, repo) = overdueDayEdit()
        vm.selectPortion(.specificDate)
        vm.selectSpecificDate(day(10))
        #expect(vm.datePickerRange?.lowerBound == calendar.startOfDay(for: day(5)))

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(vm.saveError == ErrorText.lifecycleScheduleInPast)
        #expect(repo.capturedTodoDetails == nil)
    }

    @Test func createInTheSameMonthStartsThePickerAtToday() {
        let (_, store, _) = overdueDayEdit()
        let vm = NewEditViewModel(store: store, today: day(20), calendar: calendar)
        vm.selectChip(.month(year: 2026, month: 11))
        vm.selectPortion(.specificDate)

        #expect(vm.datePickerRange?.lowerBound == calendar.startOfDay(for: day(20)))
    }

    private func overdueDayEdit() -> (NewEditViewModel, FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository())
        store.familyId = "test-family"
        store.currentUserId = "user-1"
        let now = day(20)
        store.clock = { now }
        store.members = [
            FamilyMemberInfo(
                id: "parent-1", name: "Parent", role: "parent", gender: "female",
                isBorn: true, birthDate: nil, userId: "user-1"
            )
        ]
        let stored = DateSelection.resolve(
            chip: .month(year: 2026, month: 11),
            portion: .specificDate,
            selectedDate: day(5),
            calendar: calendar,
            today: now
        )
        let todo = Todo(
            id: "todo-1", guideId: nil, title: "Overdue Todo",
            subjectKindOverride: .family, subjectMemberIdOverride: nil, sortOrder: 1,
            windowStart: stored.windowStart, windowEnd: stored.windowEnd,
            precision: stored.precision, dueAt: stored.dueAt, memo: nil,
            status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
        store.todos = [todo]
        return (NewEditViewModel(store: store, todo: todo, today: now, calendar: calendar), store, repo)
    }

    private func hostPicker(_ vm: NewEditViewModel, _ store: FamilyDataStore) async -> (UIDatePicker?, UIWindow) {
        let controller = UIHostingController(rootView: NewEditDateTimeSection(viewModel: vm).environment(store))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        for _ in 0..<20 {
            await Task.yield()
            controller.view.layoutIfNeeded()
        }
        return (findDatePicker(in: controller.view), window)
    }

    private func findDatePicker(in view: UIView) -> UIDatePicker? {
        if let picker = view as? UIDatePicker { return picker }
        for subview in view.subviews {
            if let picker = findDatePicker(in: subview) { return picker }
        }
        return nil
    }
}
