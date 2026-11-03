import Foundation
import Testing
@testable import Parentodo

private final class PromotedRequestRecorder: NotificationScheduling, @unchecked Sendable {
    var requests: [NotificationSchedulingRequest] = []
    var added: [String] = []
    var removed: [String] = []

    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        added.append(request.identifier)
        requests.append(request)
    }
    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        removed.append(contentsOf: identifiers)
        requests.removeAll { identifiers.contains($0.identifier) }
    }
    func removeAllPendingNotifications() { requests.removeAll() }
    func pendingNotificationCount() async -> Int { requests.count }
    func requestAuthorization() async throws -> Bool { true }
    func isAuthorized() async -> Bool { true }
    func registerCategories(_ categories: [[String: Any]]) {}
}

extension FuzzyNotificationVerificationTests {
    private func lifecycleTodo(
        type: TaskType = .trueFuzzyWindow,
        status: TodoStatus = .pending,
        startOffset: Int = -30,
        endOffset: Int = 5,
        title: String = "Review task"
    ) -> Todo {
        let now = Date()
        let calendar = Calendar.current
        return Todo(
            id: "lifecycle", guideId: "guide", title: title,
            subjectMemberIdOverride: nil, scheduleRule: nil, sortOrder: 0,
            windowStart: calendar.date(byAdding: .day, value: startOffset, to: now)!.isoDateString,
            windowEnd: calendar.date(byAdding: .day, value: endOffset, to: now)!.isoDateString,
            precision: .month, dueAt: nil, memo: nil, status: status,
            completedAt: nil, taskType: type, createdAt: nil
        )
    }

    private func resetLifecycleState() {
        RescheduleCoordinator.scheduledIdentifiers = []
        RescheduleCoordinator.scheduledSignatures = [:]
        RescheduleCoordinator.processLaunchCleanupDone = false
    }

    @Test("Countdown promotion produces an individual request")
    func countdown() async throws {
        resetLifecycleState()
        defer { resetLifecycleState() }
        let recorder = PromotedRequestRecorder()
        let coordinator = RescheduleCoordinator(notificationCenter: recorder)
        coordinator.todos = [lifecycleTodo(type: .preEventCountdown)]
        await coordinator.performReschedule()
        let request = try #require(recorder.requests.first { $0.userInfo["todoId"] == "lifecycle" })
        #expect(request.userInfo["taskType"] == TaskType.preEventCountdown.rawValue)
        #expect(request.categoryIdentifier == PromotedTodoScheduler.categoryIdentifier)
    }

    @Test("Repeat is stable and completion, deletion, date and type changes remove the request")
    func lifecycle() async throws {
        defer { resetLifecycleState() }
        for replacement in [
            [lifecycleTodo(status: .done)],
            [],
            [lifecycleTodo(endOffset: -3)],
            [lifecycleTodo(type: .annualCalendarEvent)]
        ] {
            resetLifecycleState()
            let recorder = PromotedRequestRecorder()
            let coordinator = RescheduleCoordinator(notificationCenter: recorder)
            coordinator.todos = [lifecycleTodo()]
            await coordinator.performReschedule()
            let request = try #require(recorder.requests.first { $0.userInfo["todoId"] == "lifecycle" })
            #expect(request.categoryIdentifier == PromotedTodoScheduler.categoryIdentifier)
            #expect(!request.repeats)
            #expect(request.interruptionLevel == NotificationPriority.high.rawValue)
            await coordinator.performReschedule()
            #expect(recorder.added.filter { $0 == request.identifier }.count == 1)
            coordinator.todos = replacement
            await coordinator.performReschedule()
            #expect(recorder.removed.contains(request.identifier))
            #expect(!recorder.requests.contains { $0.identifier == request.identifier })
        }
    }

    @Test("A future window replaces the previous promoted request")
    func futureWindowReplacesRequest() async throws {
        resetLifecycleState()
        defer { resetLifecycleState() }
        let recorder = PromotedRequestRecorder()
        let coordinator = RescheduleCoordinator(notificationCenter: recorder)
        coordinator.todos = [lifecycleTodo()]
        await coordinator.performReschedule()
        let old = try #require(recorder.requests.first { $0.userInfo["todoId"] == "lifecycle" })
        let now = Date()
        let moved = lifecycleTodo(startOffset: 2, endOffset: 5)
        #expect(PromotionEngine.checkAutoPromotion(todo: moved, today: now) != nil)
        coordinator.todos = [moved]
        await coordinator.performReschedule()
        let replacement = try #require(recorder.requests.first { $0.userInfo["todoId"] == "lifecycle" })
        let fire = try #require(Calendar.current.date(from: replacement.triggerDateComponents))
        #expect(old.identifier != replacement.identifier)
        #expect(recorder.removed.contains(old.identifier))
        #expect(!recorder.requests.contains { $0.identifier == old.identifier })
        #expect(recorder.added.contains(replacement.identifier))
        #expect(fire > now)
        let expectedDay = try #require(Calendar.current.date(byAdding: .day, value: 2, to: now))
        #expect(Calendar.current.isDate(fire, inSameDayAs: expectedDay))
    }

    @Test("Editing the title replaces content under the same identifier")
    func titleEditReplacesRequest() async throws {
        resetLifecycleState()
        defer { resetLifecycleState() }
        let recorder = PromotedRequestRecorder()
        let coordinator = RescheduleCoordinator(notificationCenter: recorder)
        coordinator.todos = [lifecycleTodo()]
        await coordinator.performReschedule()
        let old = try #require(recorder.requests.first { $0.userInfo["todoId"] == "lifecycle" })
        coordinator.todos = [lifecycleTodo(title: "Updated task")]
        await coordinator.performReschedule()
        let replacement = try #require(recorder.requests.first { $0.userInfo["todoId"] == "lifecycle" })
        #expect(replacement.identifier == old.identifier)
        #expect(old.title == "Review task")
        #expect(replacement.title == "Updated task")
        #expect(recorder.removed.filter { $0 == old.identifier }.count == 1)
        #expect(recorder.added.filter { $0 == old.identifier }.count == 2)
        #expect(recorder.requests.filter { $0.identifier == old.identifier }.count == 1)
    }
}
