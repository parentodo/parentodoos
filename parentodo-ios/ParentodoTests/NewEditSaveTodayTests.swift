import Foundation
import Testing
@testable import Parentodo

/// The sheet opens before midnight and saves after it. The server resolves the relative chip from
/// the `today` sent with the save, so that `today` must be the one the preview resolved from.
@Suite("NewEdit save today", .serialized) @MainActor
struct NewEditSaveTodayTests {

    // MARK: - Helpers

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

    /// A fixed Sunday far from the wall clock, so a save that reads `Date()` sends a different day.
    private func sundayBeforeMidnight() throws -> Date {
        try #require(
            Calendar.current.date(
                from: DateComponents(year: 2025, month: 6, day: 15, hour: 23, minute: 58)
            )
        )
    }

    // MARK: - Tests

    @Test func todaySaveSendsTheDayThePreviewShowed() async throws {
        let mockRepo = MockTodoRepository()
        let opened = try sundayBeforeMidnight()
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
        let opened = try sundayBeforeMidnight()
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
        let opened = try sundayBeforeMidnight()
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
}
