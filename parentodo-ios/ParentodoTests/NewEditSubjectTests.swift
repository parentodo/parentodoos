import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable file_length

@Suite("NewEdit subject picker", .serialized) @MainActor
// swiftlint:disable:next type_body_length
struct NewEditSubjectTests {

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
        #expect(!optionSummaries[0].1.isEmpty)
        #expect(optionSummaries[0].2 == .family)
        #expect(optionSummaries[0].3 == nil)
        #expect(optionSummaries[1].0 == "subject-undetermined")
        #expect(!optionSummaries[1].1.isEmpty)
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
}
