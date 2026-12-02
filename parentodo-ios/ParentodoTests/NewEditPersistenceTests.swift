import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length

@Suite("NewEdit persistence", .serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditPersistenceTests {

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
    @Test func saveUndeterminedSubjectIsRejectedBeforeWrite() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "test-family"

        let vm = NewEditViewModel(store: store)
        vm.title = "Undetermined Todo"
        vm.selectUndeterminedSubject()

        let result = await vm.validateAndSave()

        // The custom Todo document contract only accepts `family` or `member`
        // (functions/src/custom-todos.js and the rules both reject anything else),
        // so the sheet refuses this combination before it reaches the store.
        #expect(result == .saveFailed)
        #expect(vm.saveError?.isEmpty == false)
        #expect(mockRepo.capturedCustomTodoSubjectKind == nil)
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
    @Test func saveWithGuidePassesNilGuideId() async {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        let guide = makeGuideRecord()
        store.activeGuides = [guide]
        store.familyId = "test-family"

        // The May 2026 window must still lie ahead of the form's today (SR-074).
        let vm = NewEditViewModel(store: store, today: Date(timeIntervalSince1970: 1_777_636_800))
        vm.title = "Guide Todo"
        vm.selectGuide(guide.id)
        vm.selectChip(.month(year: 2026, month: 5))
        vm.selectPortion(.mid)

        let result = await vm.validateAndSave()

        // A Guide only picks the subject here. The row is a custom Todo, and a custom Todo
        // owns no schedule rule or anchor, so it must not claim guide ownership.
        #expect(result == .success)
        #expect(vm.saveError == nil)
        #expect(mockRepo.createCustomTodosCalled == true)
        #expect(mockRepo.capturedCustomTodoGuideId == nil)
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
}
