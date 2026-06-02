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

        let viewModel = NewEditViewModel(store: store)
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

        let repo = TodoRepository()
        let data = try repo.customTodoData(
            title: try #require(mockRepo.capturedCustomTodoTitle),
            subjectKind: try #require(mockRepo.capturedCustomTodoSubjectKind),
            memberId: try #require(mockRepo.capturedCustomTodoMemberIds.first),
            guideId: mockRepo.capturedCustomTodoGuideId,
            windowStart: try #require(mockRepo.capturedCustomTodoWindowStart),
            windowEnd: try #require(mockRepo.capturedCustomTodoWindowEnd),
            precision: try #require(mockRepo.capturedCustomTodoPrecision),
            dueAt: mockRepo.capturedCustomTodoDueAt,
            actorMemberId: try #require(mockRepo.capturedActorMemberId)
        )

        assertSelectedGrandmaSubjectDocument(data)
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

    private func assertSelectedGrandmaSubjectDocument(_ data: [String: Any]) {
        #expect(data["subject_kind"] as? String == SubjectKind.member.rawValue)
        #expect(data["subject_member_id"] as? String == "extended-grandma")
        #expect(data["guide_id"] is NSNull)
        #expect(data["assigned_member_id"] == nil)
        #expect(data["window_start"] as? String == "2026-05-11")
        #expect(data["window_end"] as? String == "2026-05-20")
        #expect(data["due_at"] is NSNull)
    }
}
