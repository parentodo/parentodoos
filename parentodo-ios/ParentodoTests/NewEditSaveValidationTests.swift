import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length

@Suite("NewEdit save validation", .serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditSaveValidationTests {

    // MARK: - Helpers

    /// The May 2026 cases below save a window that must still lie ahead of the form's today (SR-074).
    /// 2026-05-01 12:00 UTC is May 1 in every zone from UTC-11 to UTC+11.
    private let mayFirst = Date(timeIntervalSince1970: 1_777_636_800)

    private func makeStore(
        mockRepo: MockTodoRepository = MockTodoRepository(),
        mockFamilyRepo: MockFamilyRepository = MockFamilyRepository()
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: mockRepo, familyRepo: mockFamilyRepo)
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
            ),
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "Boy",
                isBorn: true,
                birthDate: nil
            )
        ]
        return store
    }

    private func makeGuideRecord(
        id: String = "guide-1",
        sourceGuideId: String = "kr_birth_preparation",
        memberIds: [String] = ["child-1"]
    ) -> GuideRecord {
        GuideRecord(
            id: id, sourceGuideId: sourceGuideId,
            anchorType: .birthDate,
            subscriptions: memberIds.map { memberId in
                GuideSubscription(
                    id: "\(id):\(memberId)",
                    guideId: sourceGuideId,
                    subjectMemberId: memberId,
                    anchorRef: AnchorRef(ownerMemberId: memberId, kind: .birthDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 0)
                )
            }
        )
    }

    // MARK: - Guide Selection

    @Test func canSaveRequiresOnlyTitle() {
        let store = makeStore()
        let vm = NewEditViewModel(store: store)

        #expect(vm.canSave == false)

        vm.title = "Test"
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
    @Test func validateDefaultSubjectCreatesFamilyTodo() async {
        let store = makeStore()
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Test"

        let result = await vm.validateAndSave()
        #expect(result == .success)
    }
    @Test func validateMemberSubjectWithoutSelectionBlocksBeforeSave() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Test"
        vm.selectedSubjectKind = .member
        vm.selectedChildIds = []

        let result = await vm.validateAndSave()

        #expect(vm.canSave == false)
        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Choose a member, Family, or Undetermined before saving.")
    }
    @Test func saveMissingFamilyIdSetsError() async {
        let store = makeStore()
        // familyId is nil → now throws
        let vm = NewEditViewModel(store: store)
        vm.title = "Test"
        vm.selectedSubjectKind = .member
        vm.selectedChildIds = Set(["child-1"])

        let result = await vm.validateAndSave()
        // Should catch the thrown error
        #expect(result != .success)
        #expect(vm.saveError != nil)
    }

    // MARK: - Resolved Window

    // MARK: - Fuzzy Date Selection

    @Test func saveCarriesMonthLateSelection() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store, today: mayFirst)
        vm.title = "Late Month"
        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.late)

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.createCustomTodosCalled == true)
        #expect(mockRepo.capturedCustomTodoTitle == "Late Month")
        #expect(mockRepo.capturedCustomTodoSubjectKind == .family)
        #expect(mockRepo.capturedCustomTodoMemberIds.isEmpty)
        #expect(mockRepo.capturedCustomTodoWindowStart == "2026-05-21")
        #expect(mockRepo.capturedCustomTodoWindowEnd == "2026-05-31")
        #expect(mockRepo.capturedCustomTodoPrecision == .monthPortion)
        #expect(
            mockRepo.capturedCustomTodoSelection ==
                TodoDateSelection(kind: .month, year: 2026, month: 5, portion: .late)
        )
        #expect(mockRepo.capturedCustomTodoToday.map(CivilDatePolicy.isCanonical) ?? false)
        #expect((1...7).contains(mockRepo.capturedCustomTodoFirstWeekday ?? 0))
    }

    @Test func saveCarriesMonthSpecificDateSelection() async throws {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store, today: mayFirst)
        vm.title = "Specific Day"
        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.specificDate)
        let selectedDate = try #require(Date.fromISODateString("2026-05-17"))
        vm.selectSpecificDate(selectedDate)

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.createCustomTodosCalled == true)
        #expect(mockRepo.capturedCustomTodoTitle == "Specific Day")
        #expect(mockRepo.capturedCustomTodoSubjectKind == .family)
        #expect(mockRepo.capturedCustomTodoMemberIds.isEmpty)
        #expect(mockRepo.capturedCustomTodoWindowStart == "2026-05-17")
        #expect(mockRepo.capturedCustomTodoWindowEnd == "2026-05-17")
        #expect(mockRepo.capturedCustomTodoPrecision == .day)
        #expect(
            mockRepo.capturedCustomTodoSelection ==
                TodoDateSelection(kind: .month, year: 2026, month: 5, portion: .date, day: 17)
        )
    }

    @Test func saveBlocksWhenSpecificDateHasNoPickedDay() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "No Day"
        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.specificDate)

        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Pick a day in the selected month before saving.")
    }

    @Test func saveBlocksWhenPickedDateIsOutsideChipMonth() async throws {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store, today: mayFirst)
        vm.title = "Out Of Month"
        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.specificDate)
        vm.selectedDate = try #require(Date.fromISODateString("2026-06-17"))

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Pick a day in the selected month before saving.")
    }

    @Test func saveCarriesSelectionForEveryChip() async {
        let cases: [(DateChipCategory, MonthPortionSelection?, TodoDateSelection)] = [
            (.today, nil, TodoDateSelection(kind: .today)),
            (.tomorrow, nil, TodoDateSelection(kind: .tomorrow)),
            (.thisWeek, nil, TodoDateSelection(kind: .thisWeek)),
            (.nextWeek, nil, TodoDateSelection(kind: .nextWeek)),
            (.month(year: 2026, month: 5), .whole,
             TodoDateSelection(kind: .month, year: 2026, month: 5, portion: .all))
        ]
        for (chip, portion, expected) in cases {
            let mockRepo = MockTodoRepository()
            let store = makeStore(mockRepo: mockRepo)
            store.familyId = "test-family"
            let vm = NewEditViewModel(store: store, today: mayFirst)
            vm.title = "Chip \(chip.id)"
            vm.selectChip(chip)
            if let portion {
                vm.selectPortion(portion)
            }

            let result = await vm.validateAndSave()

            #expect(result == .success, "\(chip.id) should save")
            #expect(mockRepo.capturedCustomTodoSelection == expected, "\(chip.id) selection")
        }
    }

    @Test func validatorRejectsACustomTodoThatClaimsAGuide() {
        let request = TodoCustomTodoRequest(
            title: "Guide Linked",
            memberIds: [],
            subjectKind: .family,
            guideId: "guide-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-31",
            precision: .monthPortion,
            dueAt: nil,
            actorMemberId: "parent-1",
            selection: TodoDateSelection(kind: .month, year: 2026, month: 5, portion: .all),
            today: "2026-11-07",
            firstWeekday: 2
        )

        do {
            try TodoCreateMutationValidator.validateCustomTodoCreate(
                familyId: "test-family",
                request: request
            )
            Issue.record("a guide-linked custom todo must be rejected")
        } catch {
            #expect(
                (error as NSError).localizedDescription == "Custom Todos cannot be linked to a guide."
            )
        }
    }

    @Test func validatorRejectsMonthSelectionWithoutYear() {
        let request = TodoCustomTodoRequest(
            title: "Invalid Selection",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-31",
            precision: .monthPortion,
            dueAt: nil,
            actorMemberId: "parent-1",
            selection: TodoDateSelection(kind: .month, month: 5, portion: .all),
            today: "2026-11-07",
            firstWeekday: 2
        )

        #expect(throws: NSError.self) {
            try TodoCreateMutationValidator.validateCustomTodoCreate(
                familyId: "test-family",
                request: request
            )
        }
    }
}
