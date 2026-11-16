import Foundation
import Testing
@testable import Parentodo

@Suite("NewEdit save today", .serialized) @MainActor
struct NewEditSaveTodayTests {

    private func makeStore(mockRepo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: mockRepo, familyRepo: MockFamilyRepository())
        store.currentUserId = "user-1"
        store.familyId = "test-family"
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
        return store
    }

    private func fixedPastSundayBeforeMidnight() throws -> Date {
        try #require(
            Calendar.current.date(
                from: DateComponents(year: 2025, month: 6, day: 15, hour: 23, minute: 58)
            )
        )
    }

    @Test func todaySaveSendsTheDayThePreviewShowed() async throws {
        let mockRepo = MockTodoRepository()
        let opened = try fixedPastSundayBeforeMidnight()
        let vm = NewEditViewModel(store: makeStore(mockRepo: mockRepo), today: opened)
        vm.title = "Before midnight"
        vm.selectChip(.today)
        let preview = vm.resolvedWindow

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(preview.windowStart == "2025-06-15")
        #expect(mockRepo.capturedCustomTodoSelection == TodoDateSelection(kind: .today))
        #expect(mockRepo.capturedCustomTodoToday == preview.windowStart)
        #expect(mockRepo.capturedCustomTodoWindowStart == preview.windowStart)
        #expect(mockRepo.capturedCustomTodoWindowEnd == preview.windowEnd)
    }

    @Test func thisWeekSaveSendsTheAnchorThatResolvesToThePreviewedWeek() async throws {
        let mockRepo = MockTodoRepository()
        let opened = try fixedPastSundayBeforeMidnight()
        let vm = NewEditViewModel(store: makeStore(mockRepo: mockRepo), today: opened)
        vm.title = "This week"
        vm.selectChip(.thisWeek)
        let preview = vm.resolvedWindow

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoSelection == TodoDateSelection(kind: .thisWeek))
        #expect(mockRepo.capturedCustomTodoToday == vm.today.isoDateString)
        #expect(mockRepo.capturedCustomTodoWindowStart == preview.windowStart)
        #expect(mockRepo.capturedCustomTodoWindowEnd == preview.windowEnd)
        let sentToday = try #require(mockRepo.capturedCustomTodoToday.flatMap(Date.fromISODateString))
        #expect(DateSelection.resolve(chip: .thisWeek, today: sentToday) == preview)
    }

    @Test func refreshedDayMovesThePreviewAndTheSave() async throws {
        let mockRepo = MockTodoRepository()
        let opened = try fixedPastSundayBeforeMidnight()
        let vm = NewEditViewModel(store: makeStore(mockRepo: mockRepo), today: opened)
        vm.title = "After midnight"
        vm.selectChip(.today)
        #expect(vm.resolvedWindow.windowStart == "2025-06-15")

        let afterMidnight = try #require(Calendar.current.date(byAdding: .minute, value: 3, to: opened))
        vm.refreshToday(afterMidnight)
        let preview = vm.resolvedWindow

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(preview.windowStart == "2025-06-16")
        #expect(mockRepo.capturedCustomTodoToday == "2025-06-16")
        #expect(mockRepo.capturedCustomTodoWindowStart == preview.windowStart)
        #expect(mockRepo.capturedCustomTodoWindowEnd == preview.windowEnd)
    }

    private func lastWeekdayBeforeMidnight() throws -> Date {
        let week = try #require(Calendar.current.dateInterval(of: .weekOfYear, for: try fixedPastSundayBeforeMidnight()))
        return week.end.addingTimeInterval(-120)
    }

    private func makeTodo(window: ResolvedWindow) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Stored",
            subjectKindOverride: .family,
            subjectMemberIdOverride: nil,
            sortOrder: 1,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            dueAt: window.dueAt,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test(arguments: [DateChipCategory.today, .tomorrow, .thisWeek])
    func editSaveAfterMidnightKeepsTheStoredWindow(chip: DateChipCategory) async throws {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        let opened = try lastWeekdayBeforeMidnight()
        let stored = DateSelection.resolve(chip: chip, today: opened)
        let todo = makeTodo(window: stored)
        store.todos = [todo]
        let vm = NewEditViewModel(store: store, todo: todo, today: opened)
        #expect(vm.selectedChip == chip)

        vm.refreshToday(try #require(Calendar.current.date(byAdding: .minute, value: 3, to: opened)))
        vm.title = "Renamed"
        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedTodoDetails?.title == "Renamed")
        #expect(mockRepo.capturedTodoDetails?.window?.start == stored.windowStart)
        #expect(mockRepo.capturedTodoDetails?.window?.end == stored.windowEnd)
    }
}
