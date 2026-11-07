import Foundation
import Testing
@testable import Parentodo

private final class RecordingNotificationScheduler: NotificationScheduling, @unchecked Sendable {
    var requests: [NotificationSchedulingRequest] = []

    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        requests.append(request)
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        requests.removeAll { identifiers.contains($0.identifier) }
    }

    func removeAllPendingNotifications() { requests.removeAll() }
    func removeAllDeliveredNotifications() {}
    func pendingNotificationCount() async -> Int { requests.count }
    func requestAuthorization() async throws -> Bool { true }
    func isAuthorized() async -> Bool { true }
    func registerCategories(_ categories: [[String: Any]]) {}
}

private func fuzzyVerificationTodo(
    id: String = UUID().uuidString,
    type: TaskType = .trueFuzzyWindow,
    status: TodoStatus = .pending,
    start: Date,
    end: Date
) -> Todo {
    Todo(
        id: id, guideId: "guide-\(id)", title: "Fuzzy verification \(id)",
        subjectMemberIdOverride: nil, scheduleRule: nil, sortOrder: 0,
        windowStart: start.isoDateString, windowEnd: end.isoDateString,
        precision: .month, dueAt: nil, memo: nil, status: status,
        completedAt: nil, taskType: type, createdAt: nil
    )
}

@Suite("Fuzzy promotion notification connection", .serialized)
@MainActor
struct FuzzyNotificationVerificationTests {
    private func resetCoordinatorState() {
        RescheduleCoordinator.scheduledIdentifiers = []
        RescheduleCoordinator.scheduledSignatures = [:]
        RescheduleCoordinator.processLaunchCleanupDone = false
    }

    private func prepareCoordinator(_ todo: Todo) -> (RescheduleCoordinator, RecordingNotificationScheduler) {
        resetCoordinatorState()
        let recorder = RecordingNotificationScheduler()
        let coordinator = RescheduleCoordinator(notificationCenter: recorder)
        coordinator.todos = [todo]
        return (coordinator, recorder)
    }

    @Test("Promoted fuzzy todo produces a future individual request and no briefing", ProcessWideStateSerialized())
    func promotedFuzzyTodoProducesIndividualRequest() async throws {
        let now = Date()
        let calendar = Calendar.current
        let todo = fuzzyVerificationTodo(
            start: try #require(calendar.date(byAdding: .day, value: -30, to: now)),
            end: try #require(calendar.date(byAdding: .day, value: 5, to: now))
        )
        let promotion = try #require(PromotionEngine.checkAutoPromotion(todo: todo, today: now))
        #expect(promotion.todoId == todo.id)
        #expect(promotion.toTrack == .track1Individual)

        let (coordinator, recorder) = prepareCoordinator(todo)
        defer { resetCoordinatorState() }
        await coordinator.performReschedule()
        #expect(!recorder.requests.contains { $0.categoryIdentifier == "briefingCategory" })
        let request = try #require(
            recorder.requests.first { $0.userInfo[NotificationUserInfoKey.todoId] == todo.id },
            "A promoted fuzzy Todo must produce an individual notification request linked to the Todo"
        )
        #expect(request.categoryIdentifier != "briefingCategory")
        let nextTrigger: Date?
        if request.repeats {
            nextTrigger = calendar.nextDate(after: now, matching: request.triggerDateComponents, matchingPolicy: .nextTime)
        } else {
            nextTrigger = calendar.date(from: request.triggerDateComponents)
        }
        #expect(try #require(nextTrigger) > now)
    }

    @Test("Annual event produces a briefing request", ProcessWideStateSerialized())
    func annualEventProducesBriefing() async throws {
        let now = Date()
        let end = try #require(Calendar.current.date(byAdding: .day, value: 5, to: now))
        let todo = fuzzyVerificationTodo(type: .annualCalendarEvent, start: now, end: end)
        let (coordinator, recorder) = prepareCoordinator(todo)
        defer { resetCoordinatorState() }
        await coordinator.performReschedule()
        #expect(recorder.requests.contains { $0.categoryIdentifier == "briefingCategory" })
    }

    @Test("Done fuzzy todo produces no requests", ProcessWideStateSerialized())
    func doneFuzzyTodoProducesNoRequests() async throws {
        let now = Date()
        let calendar = Calendar.current
        let todo = fuzzyVerificationTodo(
            status: .done,
            start: try #require(calendar.date(byAdding: .day, value: -30, to: now)),
            end: try #require(calendar.date(byAdding: .day, value: 5, to: now))
        )
        let (coordinator, recorder) = prepareCoordinator(todo)
        defer { resetCoordinatorState() }
        await coordinator.performReschedule()
        #expect(recorder.requests.isEmpty)
    }
}

@Suite("Current fuzzy boundary behavior")
struct FuzzyBoundaryCharacterizationTests {
    @Test("Current promotion boundary at 8, 7 and 6 days", ProcessWideStateSerialized())
    func promotionBoundary() throws {
        let calendar = Calendar.current
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 12)))
        let start = try #require(calendar.date(byAdding: .day, value: -30, to: now))
        for (days, promoted) in [(8, false), (7, true), (6, true)] {
            let end = try #require(calendar.date(byAdding: .day, value: days, to: now))
            let todo = fuzzyVerificationTodo(start: start, end: end)
            #expect((PromotionEngine.checkAutoPromotion(todo: todo, today: now) != nil) == promoted)
        }
    }

    @Test("Current exposure helper and descriptor behavior is not a delivery-count contract", ProcessWideStateSerialized())
    func exposureAndDescriptors() throws {
        let calendar = Calendar.current
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 12)))
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        for (days, expectedCount) in [(7, 1), (8, 2), (14, 2), (15, 3), (20, 3), (21, 3)] {
            let end = try #require(calendar.date(byAdding: .day, value: days, to: start))
            let todo = fuzzyVerificationTodo(start: start, end: end)
            #expect(BriefingScheduler.exposureDates(todo: todo).count == expectedCount)
            #expect(!BriefingScheduler.shouldExpose(todo: todo, today: nextDay))
            let descriptors = BriefingScheduler.descriptors(track2Todos: [todo], today: nextDay)
            #expect(descriptors.isEmpty == (expectedCount == 3))
        }
    }
}
