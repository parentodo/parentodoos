import SwiftUI
import Testing
import UIKit
@testable import Parentodo

/// SR-032 (Q-01): the edit form's day picker starts at today. When the Date chip of an overdue
/// day Todo of this month is tapped, the real graphical picker shows a range that excludes the
/// stored day. Saving with no day picked must keep the stored day, not a clamped one.
@Suite("NewEdit date picker keeps the stored day", .serialized) @MainActor
struct NewEditDatePickerStoredDayTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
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
        #expect(range.lowerBound > day(5))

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

    private func findDatePicker(in view: UIView) -> UIDatePicker? {
        if let picker = view as? UIDatePicker { return picker }
        for subview in view.subviews {
            if let picker = findDatePicker(in: subview) { return picker }
        }
        return nil
    }
}
