import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length

@Suite("NewEdit save validation", .serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditSaveValidationTests {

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
}
