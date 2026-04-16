import Testing
import Foundation
@testable import Parentodo

@Suite(.serialized) @MainActor
struct NewEditViewModelTests {

    // MARK: - Helpers

    private func makeStore(
        mockRepo: MockTodoRepository = MockTodoRepository()
    ) -> FamilyDataStore {
        FamilyDataStore(todoRepo: mockRepo)
    }

    private func makeGuideRecord(
        id: String = "guide-1",
        sourceGuideId: String = "kr_birth_preparation",
        memberIds: [String] = ["child-1"]
    ) -> GuideRecord {
        GuideRecord(
            id: id, sourceGuideId: sourceGuideId,
            anchorType: .birthDate,
            assignedMemberIds: memberIds
        )
    }

    // MARK: - Guide Selection

    @Test func selectGuideAutoSelectsChildren() {
        let store = makeStore()
        let guide = makeGuideRecord(
            memberIds: ["child-1", "child-2"]
        )
        store.activeGuides = [guide]

        let vm = NewEditViewModel(store: store)
        vm.selectGuide(guide)

        #expect(vm.selectedGuide?.id == "guide-1")
        #expect(
            vm.selectedChildIds == Set(["child-1", "child-2"])
        )
    }

    @Test func selectNoneGuideKeepsManualSelection() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)
        vm.selectedChildIds = Set(["child-1"])
        vm.selectGuide(nil)

        #expect(vm.selectedGuide == nil)
        #expect(vm.selectedChildIds == Set(["child-1"]))
    }

    // MARK: - Date Chip Selection

    @Test func selectMonthChipShowsPortionRow() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        #expect(vm.showPortionRow == true)

        vm.selectChip(.today)
        #expect(vm.showPortionRow == false)
    }

    @Test func selectChipResetsAllState() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.mid)
        vm.selectPortion(.specificDate)

        // Now switch chip — should reset everything
        vm.selectChip(.today)
        #expect(vm.selectedPortion == nil)
        #expect(vm.selectedDate == nil)
        #expect(vm.showCalendarPicker == false)
    }

    @Test func selectSpecificDateKeepsCalendarOpen() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.specificDate)
        #expect(vm.showCalendarPicker == true)

        let date = Date()
        vm.selectSpecificDate(date)
        #expect(vm.selectedDate == date)
        // Calendar stays open
        #expect(vm.showCalendarPicker == true)
    }

    // MARK: - canSave

    @Test func canSaveRequiresTitleAndChild() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        #expect(vm.canSave == false)

        vm.title = "Test"
        #expect(vm.canSave == false)

        vm.selectedChildIds = Set(["child-1"])
        #expect(vm.canSave == true)
    }

    @Test func canSaveRejectsWhitespaceOnlyTitle() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)
        vm.title = "   "
        vm.selectedChildIds = Set(["child-1"])
        #expect(vm.canSave == false)
    }

    @Test func canSaveRejectsNewlineOnlyTitle() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)
        vm.title = "\n\n"
        vm.selectedChildIds = Set(["child-1"])
        #expect(vm.canSave == false)
    }

    // MARK: - Save (batch)

    @Test func saveBatchesMultipleChildren() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Test Todo"
        vm.selectedChildIds = Set(["child-1", "child-2"])
        vm.selectChip(.today)

        let result = await vm.validateAndSave()
        #expect(result == .success)
        #expect(mockRepo.createCustomTodosCalled == true)
        #expect(
            Set(mockRepo.capturedCustomTodoMemberIds)
                == Set(["child-1", "child-2"])
        )
    }

    @Test func saveWithGuidePassesGuideId() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        let guide = makeGuideRecord()
        store.activeGuides = [guide]
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Guide Todo"
        vm.selectGuide(guide)
        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.mid)

        let result = await vm.validateAndSave()
        #expect(result == .success)
        #expect(
            mockRepo.capturedCustomTodoGuideId == "guide-1"
        )
    }

    @Test func saveWithoutGuidePassesNilGuideId() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Custom Todo"
        vm.selectedChildIds = Set(["child-1"])
        vm.selectChip(.tomorrow)

        let result = await vm.validateAndSave()
        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoGuideId == nil)
    }

    // MARK: - Validation

    @Test func validateEmptyTitleReturnsEmptyTitle() async {
        let store = makeStore()
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = ""
        vm.selectedChildIds = Set(["child-1"])

        let result = await vm.validateAndSave()
        #expect(result == .emptyTitle)
        #expect(vm.showTitleError == true)
    }

    @Test func validateNoChildReturnsNoChild() async {
        let store = makeStore()
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Test"

        let result = await vm.validateAndSave()
        #expect(result == .noChildSelected)
        #expect(vm.saveError != nil)
    }

    @Test func saveMissingFamilyIdSetsError() async {
        let store = makeStore()
        // familyId is nil → now throws
        let vm = NewEditViewModel(store: store)
        vm.title = "Test"
        vm.selectedChildIds = Set(["child-1"])

        let result = await vm.validateAndSave()
        // Should catch the thrown error
        #expect(result != .success)
        #expect(vm.saveError != nil)
    }

    // MARK: - Resolved Window

    @Test func resolvedWindowMatchesSelectedChip() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.today)
        let result = vm.resolvedWindow
        #expect(result.precision == .day)
        #expect(result.windowStart == Date().isoDateString)
    }

    @Test func resolvedWindowWithMonthPortion() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.early)
        let result = vm.resolvedWindow
        #expect(result.precision == .monthPortion)
        #expect(result.windowStart == "2026-05-01")
        #expect(result.windowEnd == "2026-05-10")
    }
}
