import Foundation
@testable import Parentodo

// MARK: - Shared helpers for the app-layer coverage test files

func relativeDateString(_ offsetDays: Int) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar.current
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: Calendar.current.date(byAdding: .day, value: offsetDays, to: Date())!)
}

func coverageTodo(
    id: String = "todo-1",
    guideId: String? = "guide-1",
    title: String = "Test Todo",
    taskType: TaskType? = .hardLegalDeadline,
    subjectMemberId: String? = nil,
    windowStart: String = relativeDateString(-30),
    windowEnd: String = relativeDateString(365),
    status: TodoStatus = .pending
) -> Todo {
    Todo(
        id: id,
        guideId: guideId,
        title: title,
        subjectMemberIdOverride: subjectMemberId,
        scheduleRule: nil,
        sortOrder: 0,
        windowStart: windowStart,
        windowEnd: windowEnd,
        precision: .month,
        dueAt: nil,
        memo: nil,
        status: status,
        completedAt: nil,
        taskType: taskType,
        createdAt: nil
    )
}
@MainActor
func awaitForegroundReschedule(_ coordinator: RescheduleCoordinator) async throws {
    let generation = coordinator.rescheduleGeneration
    coordinator.rescheduleOnForeground()
    try await coordinator.waitForRescheduleForTesting(after: generation)
}

@MainActor
func awaitRescheduleCompletion(
    _ coordinator: RescheduleCoordinator,
    after generation: Int
) async throws {
    try await coordinator.waitForRescheduleForTesting(after: generation)
}

func coverageDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
    var c = DateComponents()
    c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute; c.second = 0
    return Calendar.current.date(from: c)!
}


// MARK: - Test-only Mock Helpers

/// A notification center mock that throws on requestAuthorization.
final class ThrowingMockNotificationCenter: NotificationScheduling, @unchecked Sendable {
    struct MockError: Error {}

    var stubbedIsAuthorized = false

    func addNotification(_ request: NotificationSchedulingRequest) async throws {}

    func removePendingNotifications(withIdentifiers identifiers: [String]) {}
    func removeAllPendingNotifications() {}
    func removeAllDeliveredNotifications() {}
    func pendingNotificationCount() async -> Int { 0 }

    func requestAuthorization() async throws -> Bool {
        throw MockError()
    }

    func isAuthorized() async -> Bool {
        stubbedIsAuthorized
    }

    func registerCategories(_ categories: [[String: Any]]) {}
}

/// A TodoRepository that always throws.
@MainActor
final class FailingMockTodoRepository: TodoRepositoryProtocol {
    struct MockError: Error {}

    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws {
        throw MockError()
    }
    func queueGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws -> TodoGuideCreateProjection {
        throw MockError()
    }
    func loadOperations(familyId: String) async throws -> [TodoMutationOperation] { throw MockError() }
    func listenToOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? { nil }
    func drainOperations(familyId: String) async {}
    func fetchTodos(familyId: String) async throws -> [Todo] { throw MockError() }
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo] { throw MockError() }
    func fetchGuides(familyId: String) async throws -> [GuideRecord] { throw MockError() }
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn _: String?
    ) async throws {
        throw MockError()
    }
    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        throw MockError()
    }
    func updateCustomTodoDetails(
        familyId: String, todoId: String, title: String, memo: String?,
        actorMemberId: String
    ) async throws {
        throw MockError()
    }
    func updateCustomTodoDetails(_ edit: TodoDetailsEdit) async throws {
        throw MockError()
    }
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws { throw MockError() }
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        throw MockError()
    }
    func batchUpdateTodos(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) async throws {
        throw MockError()
    }
    func shiftTodosWithChainCommitted(
        familyId: String,
        payload: TodoScheduleShiftPayload
    ) async throws -> [Todo] {
        throw MockError()
    }
    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle? { nil }
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle? { nil }
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] { throw MockError() }
    func fetchMembersFromServer(familyId: String) async throws -> [FamilyMemberInfo] { throw MockError() }
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig { throw MockError() }
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws { throw MockError() }
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws {
        throw MockError()
    }
}
