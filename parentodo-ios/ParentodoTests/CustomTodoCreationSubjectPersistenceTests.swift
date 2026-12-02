import Testing
import Foundation
@testable import Parentodo

@Suite("Custom Todo creation subject persistence", .serialized) @MainActor
struct CustomTodoCreationSubjectPersistenceTests {
    @Test("selected subject label writes member subject fields")
    func selectedSubjectLabelWritesMemberSubjectFields() async throws {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "family-1"
        store.members.append(
            FamilyMemberInfo(
                id: "extended-grandma",
                name: "Grandma",
                role: MemberRole.extended.rawValue,
                gender: "unknown",
                isBorn: true,
                birthDate: nil
            )
        )

        // The May 2026 window must still lie ahead of the form's today (SR-074).
        let viewModel = NewEditViewModel(store: store, today: Date(timeIntervalSince1970: 1_777_636_800))
        let grandmaOption = try #require(
            viewModel.subjectPickerOptions.first { $0.label == "Grandma" }
        )
        viewModel.selectSubjectOption(grandmaOption)
        viewModel.title = "Call Grandma"
        viewModel.selectChip(.month(year: 2026, month: 5))
        viewModel.selectPortion(.mid)

        let result = await viewModel.validateAndSave()

        #expect(result == .success)
        #expect(mockRepo.capturedCustomTodoSubjectKind == .member)
        #expect(mockRepo.capturedCustomTodoMemberIds == ["extended-grandma"])

        #expect(mockRepo.capturedCustomTodoTitle == "Call Grandma")
        #expect(mockRepo.capturedCustomTodoGuideId == nil)
        #expect(mockRepo.capturedCustomTodoWindowStart == "2026-05-11")
        #expect(mockRepo.capturedCustomTodoWindowEnd == "2026-05-20")
        #expect(mockRepo.capturedCustomTodoPrecision == .monthPortion)
        #expect(mockRepo.capturedCustomTodoDueAt == nil)
        #expect(mockRepo.capturedActorMemberId == "parent-1")
    }

    @Test("family subject persists without member ids")
    func familySubjectPersistsWithoutMemberIds() async throws {
        let mockRepo = MockTodoRepository()
        let store = makeStore(mockRepo: mockRepo)
        store.familyId = "family-1"

        try await store.createCustomTodos(
            request: CustomTodoCreationRequest(
                title: "Family planning",
                memberIds: [],
                subjectKind: .family,
                guideId: nil,
                windowStart: "2026-05-01",
                windowEnd: "2026-05-01",
                precision: .day,
                dueAt: nil
            )
        )

        #expect(mockRepo.capturedCustomTodoSubjectKind == .family)
        #expect(mockRepo.capturedCustomTodoMemberIds.isEmpty)
        #expect(mockRepo.capturedActorMemberId == "parent-1")
    }

    private func makeStore(mockRepo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: mockRepo)
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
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

}
