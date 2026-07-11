import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length
@Suite(.serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditViewModelTests {

    // MARK: - Helpers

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
        vm.selectedSubjectKind = .member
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

    @Test func saveBatchesMultipleChildren() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        store.members.append(
            FamilyMemberInfo(
                id: "child-2",
                name: "Second Child",
                role: MemberRole.child.rawValue,
                gender: "Girl",
                isBorn: true,
                birthDate: nil
            )
        )

        let vm = NewEditViewModel(store: store)
        vm.title = "Test Todo"
        vm.selectedSubjectKind = .member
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

    @Test func subjectPickerExposesFamilyMembers() {
        let store = makeStore()
        store.members.append(
            FamilyMemberInfo(
                id: "extended-1",
                name: "Grandma",
                role: MemberRole.extended.rawValue,
                gender: "unknown",
                isBorn: true,
                birthDate: nil
            )
        )

        let vm = NewEditViewModel(store: store)

        #expect(vm.subjectMembers.map(\.id) == ["parent-1", "child-1", "extended-1"])
    }

    @Test func subjectPickerOptionsCoverEveryLabelCategory() {
        let store = makeStore()
        store.members.append(
            FamilyMemberInfo(
                id: "extended-1",
                name: "Grandma",
                role: MemberRole.extended.rawValue,
                gender: "unknown",
                isBorn: true,
                birthDate: nil
            )
        )

        let vm = NewEditViewModel(store: store)
        let optionSummaries = vm.subjectPickerOptions.map { option in
            (
                option.id,
                option.label,
                option.category,
                option.memberId
            )
        }

        #expect(optionSummaries.count == 5)
        #expect(optionSummaries[0].0 == "subject-family")
        #expect(optionSummaries[0].1 == "Family")
        #expect(optionSummaries[0].2 == .family)
        #expect(optionSummaries[0].3 == nil)
        #expect(optionSummaries[1].0 == "subject-undetermined")
        #expect(optionSummaries[1].1 == "Undetermined")
        #expect(optionSummaries[1].2 == .undetermined)
        #expect(optionSummaries[1].3 == nil)
        #expect(optionSummaries[2].1 == "Parent")
        #expect(optionSummaries[2].2 == .member)
        #expect(optionSummaries[2].3 == "parent-1")
        #expect(optionSummaries[3].1 == "Child")
        #expect(optionSummaries[3].2 == .member)
        #expect(optionSummaries[3].3 == "child-1")
        #expect(optionSummaries[4].1 == "Grandma")
        #expect(optionSummaries[4].2 == .extended)
        #expect(optionSummaries[4].3 == "extended-1")
    }

    @Test func subjectPickerOptionSelectionSupportsAllLabelCategories() throws {
        let store = makeStore()
        store.members.append(
            FamilyMemberInfo(
                id: "extended-1",
                name: "Grandma",
                role: MemberRole.extended.rawValue,
                gender: "unknown",
                isBorn: true,
                birthDate: nil
            )
        )

        let vm = NewEditViewModel(store: store)
        let familyOption = try #require(
            vm.subjectPickerOptions.first { $0.category == .family }
        )
        let undeterminedOption = try #require(
            vm.subjectPickerOptions.first { $0.category == .undetermined }
        )
        let memberOption = try #require(
            vm.subjectPickerOptions.first {
                $0.category == .member && $0.memberId == "parent-1"
            }
        )
        let extendedOption = try #require(
            vm.subjectPickerOptions.first { $0.category == .extended }
        )

        vm.selectSubjectOption(memberOption)
        #expect(vm.selectedSubjectKind == .member)
        #expect(vm.selectedChildIds == Set(["parent-1"]))
        #expect(vm.isSubjectOptionSelected(memberOption) == true)

        vm.selectSubjectOption(familyOption)
        #expect(vm.selectedSubjectKind == .family)
        #expect(vm.selectedChildIds.isEmpty)
        #expect(vm.isSubjectOptionSelected(familyOption) == true)

        vm.selectSubjectOption(undeterminedOption)
        #expect(vm.selectedSubjectKind == .undetermined)
        #expect(vm.selectedChildIds.isEmpty)
        #expect(vm.isSubjectOptionSelected(undeterminedOption) == true)

        vm.selectSubjectOption(extendedOption)
        #expect(vm.selectedSubjectKind == .member)
        #expect(vm.selectedChildIds == Set(["extended-1"]))
        #expect(vm.isSubjectOptionSelected(extendedOption) == true)
    }

    @Test func saveFamilySubjectPersistsFamilyFields() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Family Todo"
        vm.selectFamilySubject()

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoSubjectKind == .family)
        #expect(mockRepo.capturedCustomTodoMemberIds.isEmpty)
    }

    @Test func saveUndeterminedSubjectPersistsUndeterminedFields() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Undetermined Todo"
        vm.selectUndeterminedSubject()

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoSubjectKind == .undetermined)
        #expect(mockRepo.capturedCustomTodoMemberIds.isEmpty)
    }

    @Test func saveMemberSubjectPersistsSelectedMemberFields() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Member Todo"
        vm.toggleMemberSubject("child-1")

        let result = await vm.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoSubjectKind == .member)
        #expect(mockRepo.capturedCustomTodoMemberIds == ["child-1"])
    }

    @Test func createExtendedMemberPersistsLabelAndSelectsItForSave() async {
        let mockRepo = MockTodoRepository()
        let mockFamilyRepo = MockFamilyRepository()
        mockFamilyRepo.stubbedExtendedMember = FamilyMemberInfo(
            id: "extended-grandma",
            name: "Grandma",
            role: MemberRole.extended.rawValue,
            gender: "unknown",
            isBorn: true,
            birthDate: nil
        )
        let store = makeStore(mockRepo: mockRepo, mockFamilyRepo: mockFamilyRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.extendedMemberLabel = " Grandma "
        await vm.createAndSelectExtendedMember()
        vm.title = "Call Grandma"

        let result = await vm.validateAndSave()

        #expect(mockFamilyRepo.createExtendedMemberCalled == true)
        #expect(mockFamilyRepo.capturedExtendedMemberFamilyId == "test-family")
        #expect(mockFamilyRepo.capturedExtendedMemberLabel == "Grandma")
        #expect(store.members.contains { $0.id == "extended-grandma" && $0.memberRole == .extended })
        #expect(vm.selectedSubjectKind == .member)
        #expect(vm.selectedChildIds == Set(["extended-grandma"]))
        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoSubjectKind == .member)
        #expect(mockRepo.capturedCustomTodoMemberIds == ["extended-grandma"])
    }

    @Test func blankExtendedMemberLabelDisablesAddAndBlocksMemberRepositoryWrite() async {
        let mockRepo = MockTodoRepository()
        let mockFamilyRepo = MockFamilyRepository()
        let store = makeStore(mockRepo: mockRepo, mockFamilyRepo: mockFamilyRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.extendedMemberLabel = "   "

        #expect(vm.canCreateExtendedMember == false)

        await vm.createAndSelectExtendedMember()

        #expect(mockFamilyRepo.createExtendedMemberCalled == false)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.extendedMemberError == "Enter a label before adding an extended member.")
        #expect(vm.selectedSubjectKind == .family)
        #expect(vm.selectedChildIds.isEmpty)
    }

    @Test func pendingWhitespaceExtendedMemberLabelDisablesSaveAndBlocksRepositoryWrites() async {
        let mockRepo = MockTodoRepository()
        let mockFamilyRepo = MockFamilyRepository()
        let store = makeStore(mockRepo: mockRepo, mockFamilyRepo: mockFamilyRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Family Todo"
        vm.extendedMemberLabel = "   "

        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockFamilyRepo.createExtendedMemberCalled == false)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.extendedMemberError == "Enter a label before adding an extended member.")
        #expect(vm.saveError == "Enter a label before adding an extended member.")
    }

    @Test func pendingExtendedMemberLabelDisablesSaveUntilAddedOrCleared() async {
        let mockRepo = MockTodoRepository()
        let mockFamilyRepo = MockFamilyRepository()
        let store = makeStore(mockRepo: mockRepo, mockFamilyRepo: mockFamilyRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Family Todo"
        vm.extendedMemberLabel = "Grandma"

        #expect(vm.canCreateExtendedMember == true)
        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockFamilyRepo.createExtendedMemberCalled == false)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.extendedMemberError == "Add the extended member label or clear it before saving.")
        #expect(vm.saveError == "Add the extended member label or clear it before saving.")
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
        vm.selectedSubjectKind = .member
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

    @Test func deselectingLastMemberDisablesSaveAndBlocksRepositoryWrite() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Member Todo"

        vm.toggleMemberSubject("child-1")
        #expect(vm.canSave == true)

        vm.toggleMemberSubject("child-1")
        #expect(vm.selectedSubjectKind == .member)
        #expect(vm.selectedChildIds.isEmpty)
        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Choose a member, Family, or Undetermined before saving.")
    }

    @Test func guideWithoutSubjectMembersDisablesSaveAndBlocksRepositoryWrite() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let guide = makeGuideRecord(memberIds: [])
        store.activeGuides = [guide]
        let vm = NewEditViewModel(store: store)
        vm.title = "Guide Todo"

        vm.selectGuide(guide)

        #expect(vm.selectedSubjectKind == .member)
        #expect(vm.selectedChildIds.isEmpty)
        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Choose a member, Family, or Undetermined before saving.")
    }

    @Test func familySubjectWithSelectedMembersDisablesSaveAndBlocksRepositoryWrite() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Family Todo"
        vm.selectedSubjectKind = .family
        vm.selectedChildIds = ["child-1"]

        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Family Todos cannot include selected members.")
    }

    @Test func undeterminedSubjectWithSelectedMembersDisablesSaveAndBlocksRepositoryWrite() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Undetermined Todo"
        vm.selectedSubjectKind = .undetermined
        vm.selectedChildIds = ["child-1"]

        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Undetermined Todos cannot include selected members.")
    }

    @Test func staleMemberSelectionDisablesSaveAndBlocksRepositoryWrite() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"
        let vm = NewEditViewModel(store: store)
        vm.title = "Archived Member Todo"
        vm.selectedSubjectKind = .member
        vm.selectedChildIds = ["archived-child"]

        #expect(vm.canSave == false)

        let result = await vm.validateAndSave()

        #expect(result == .saveFailed)
        #expect(mockRepo.createCustomTodosCalled == false)
        #expect(vm.saveError == "Choose an active family member before saving.")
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
