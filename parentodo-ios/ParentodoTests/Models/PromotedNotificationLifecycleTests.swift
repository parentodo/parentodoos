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
    func removeAllDeliveredNotifications() {}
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

    @Test("Month-end grace survives a foreground reconciliation across midnight", ProcessWideStateSerialized())
    func monthEndGraceAcrossMidnight() async throws {
        resetLifecycleState()
        defer { resetLifecycleState() }
        let recorder = PromotedRequestRecorder()
        let coordinator = RescheduleCoordinator(notificationCenter: recorder)
        coordinator.todos = [Todo(
            id: "month-grace", guideId: "guide", title: "Monthly task", sortOrder: 0,
            windowStart: "2026-04-01", windowEnd: "2026-04-30", precision: .month,
            dueAt: nil, memo: nil, status: .pending, completedAt: nil,
            taskType: .calendarMonthAnchor, createdAt: nil
        )]
        let calendar = NotificationCivilDate.calendar(in: .current)
        let day = try #require(NotificationCivilDate.parse("2026-04-30"))
        let afternoon = try #require(calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day))
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let morning = try #require(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: nextDay))
        let deadline = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: nextDay))
        await coordinator.performReschedule(now: afternoon)
        let request = try #require(recorder.requests.first { $0.userInfo["todoId"] == "month-grace" })
        #expect(calendar.date(from: request.triggerDateComponents) == deadline)
        await coordinator.performReschedule(now: morning)
        #expect(recorder.requests.contains { $0.identifier == request.identifier })
        #expect(!recorder.removed.contains(request.identifier))
        await coordinator.performReschedule(now: deadline)
        #expect(!recorder.requests.contains { $0.identifier == request.identifier })
    }

    @Test("One-shot briefings retain their reserved budget and refresh after a past trigger", ProcessWideStateSerialized())
    func oneShotBriefingBudgetAndReconciliation() async throws {
        resetLifecycleState()
        defer { resetLifecycleState() }
        let recorder = PromotedRequestRecorder()
        let coordinator = RescheduleCoordinator(notificationCenter: recorder)
        let calendar = Calendar.current
        let day = try #require(NotificationCivilDate.parse("2026-04-13"))
        let before = try #require(calendar.date(bySettingHour: 7, minute: 0, second: 0, of: day))
        let after = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day))
        var preview = Todo(
            id: "preview", title: "Latest preview", sortOrder: 0,
            windowStart: "2026-04-13", windowEnd: "2026-04-14", precision: .day,
            dueAt: nil, memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
        let legal = (0..<70).map { index in
            Todo(
                id: "legal-\(index)", guideId: "legal-guide", title: "Deadline", sortOrder: index,
                windowStart: "2026-04-13", windowEnd: "2026-04-14", precision: .day,
                dueAt: nil, memo: nil, status: .pending, completedAt: nil,
                taskType: .hardLegalDeadline, createdAt: nil
            )
        }
        coordinator.todos = [preview] + legal
        await coordinator.performReschedule(now: before)
        #expect(recorder.requests.count == SlotAllocator.totalSlots)
        let initial = try #require(recorder.requests.first { $0.categoryIdentifier == "briefingCategory" })
        #expect(!initial.repeats)
        #expect(initial.body.contains("Latest preview"))
        #expect(initial.triggerDateComponents.day == 13)
        #expect(initial.triggerDateComponents.hour == 8)
        #expect(initial.triggerDateComponents.weekday == nil)
        preview.title = "Refreshed preview"
        coordinator.todos = [preview] + legal
        await coordinator.performReschedule(now: after)
        let refreshed = try #require(recorder.requests.first { $0.identifier == initial.identifier })
        #expect(!refreshed.repeats)
        #expect(refreshed.body.contains("Refreshed preview"))
        #expect(refreshed.triggerDateComponents.day == 14)
        #expect(refreshed.triggerDateComponents.hour == 8)
        #expect(recorder.removed.contains(initial.identifier))
    }

    @Test("Countdown promotion produces an individual request", ProcessWideStateSerialized())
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

    @Test("Repeat is stable and completion, deletion, date and type changes remove the request", ProcessWideStateSerialized())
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

    @Test("A future window replaces the previous promoted request", ProcessWideStateSerialized())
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

    @Test("Editing the title replaces content under the same identifier", ProcessWideStateSerialized())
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
