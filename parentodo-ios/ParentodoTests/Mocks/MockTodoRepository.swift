import Foundation
@testable import Parentodo

@MainActor
final class MockTodoRepository: TodoRepositoryProtocol {
    var createTodosCalled = false
    var capturedFamilyId: String?
    var capturedGuideId: String?
    var capturedMemberId: String?
    var capturedAnchorDate: Date?

    var stubbedTodos: [Todo] = []
    var toggleCalled = false
    var capturedToggleTodoId: String?

    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws {
        createTodosCalled = true
        capturedFamilyId = familyId
        capturedGuideId = guide.id
        capturedMemberId = memberId
        capturedAnchorDate = anchorDate
    }

    func fetchTodos(familyId: String) async throws -> [Todo] {
        stubbedTodos
    }

    var stubbedGuides: [GuideRecord] = []

    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        stubbedGuides
    }

    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus
    ) async throws {
        toggleCalled = true
        capturedToggleTodoId = todoId
    }

    func softDeleteTodo(familyId: String, todoId: String) async throws {
        // stub
    }

    var unsubscribeGuideCalled = false
    var approveGuideUpgradeCalled = false
    var capturedApprovedGuideVersion: Int?

    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        unsubscribeGuideCalled = true
    }

    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        approveGuideUpgradeCalled = true
        capturedApprovedGuideVersion = toVersion
    }

    var batchUpdateCalled = false
    var capturedBatchUpdates: [(todoId: String, fields: [String: Any])] = []

    func batchUpdateTodos(familyId: String, updates: [(todoId: String, fields: [String: Any])]) async throws {
        batchUpdateCalled = true
        capturedBatchUpdates = updates
    }

    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle? {
        // Return nil — mock does not provide real-time listening
        return nil
    }

    var stubbedMembers: [FamilyMemberInfo] = []

    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        stubbedMembers
    }

    var stubbedBriefingConfig: BriefingConfig = .systemDefault

    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig {
        stubbedBriefingConfig
    }

    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws {
        // stub
    }

    var capturedTaskTypeUpdates: [(todoId: String, taskType: TaskType)] = []

    func updateTaskTypes(familyId: String, updates: [(todoId: String, taskType: TaskType)]) async throws {
        capturedTaskTypeUpdates = updates
    }

    var createCustomTodosCalled = false
    var capturedCustomTodoTitle: String?
    var capturedCustomTodoGuideId: String?
    var capturedCustomTodoMemberIds: [String] = []
    var capturedCustomTodoSubjectKind: SubjectKind?

    func createCustomTodos(
        familyId: String,
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?
    ) async throws {
        createCustomTodosCalled = true
        capturedCustomTodoTitle = title
        capturedCustomTodoGuideId = guideId
        capturedCustomTodoMemberIds = memberIds
        capturedCustomTodoSubjectKind = subjectKind
    }
}
