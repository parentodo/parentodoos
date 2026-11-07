import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("RescheduleCoordinator — notification content", .serialized)
struct RescheduleNotificationContentTests {
    @Test("rescheduleOnForeground with empty todos produces no notifications", ProcessWideStateSerialized())
    @MainActor func emptyTodos() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.isEmpty)
    }

    @Test("rescheduleOnForeground with hard legal todo schedules notifications", ProcessWideStateSerialized())
    @MainActor func hardLegalTodo() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        // Create a todo with a future deadline
        let todo = coverageTodo(
            id: "legal-1",
            title: "Submit passport application",
            taskType: .hardLegalDeadline,
            windowStart: relativeDateString(30),
            windowEnd: relativeDateString(60),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains { $0.contains("legal-1") }, "Expected hard-legal notification descriptor")
    }

    @Test("rescheduleOnForeground with daily habit todo schedules repeating initial", ProcessWideStateSerialized())
    @MainActor func dailyHabitTodo() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = coverageTodo(
            id: "habit-1",
            title: "Morning teeth brushing",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains("habit-1_initial_daily"), "Expected daily-habit initial descriptor")
    }

    @Test("rescheduleOnForeground with track 2 briefing todo schedules briefing", ProcessWideStateSerialized())
    @MainActor func briefingTodo() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        // Use a todo with future window that falls into "thisWeek" or "nextWeek"
        let calendar = Calendar.current
        let today = Date()
        let startOfWeek = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)
        var mondayComps = DateComponents()
        mondayComps.weekday = 2
        mondayComps.yearForWeekOfYear = startOfWeek.yearForWeekOfYear
        mondayComps.weekOfYear = startOfWeek.weekOfYear
        let monday = calendar.date(from: mondayComps)!
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday)!
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let todo = coverageTodo(
            id: "briefing-1",
            title: "Check kindergarten registration",
            taskType: .annualCalendarEvent,
            windowStart: fmt.string(from: monday),
            windowEnd: fmt.string(from: sunday),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains { $0.contains("briefing") }, "Expected briefing descriptor")
    }

    @Test("rescheduleOnForeground skips done todos", ProcessWideStateSerialized())
    @MainActor func skipsDoneTodos() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = coverageTodo(
            id: "done-1",
            taskType: .hardLegalDeadline,
            status: .done
        )
        coordinator.todos = [todo]
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.isEmpty)
    }

    @Test("rescheduleOnForeground with cooldown habit skips follow-ups", ProcessWideStateSerialized())
    @MainActor func cooldownHabitSkipsFollowups() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = coverageTodo(
            id: "habit-cool",
            title: "Exercise",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        // Build up a streak past cooldown threshold (21 days)
        let today = Date()
        for _ in 0..<22 {
            coordinator.recordHabitCompletion(todoId: "habit-cool", on: today)
        }
        #expect(coordinator.habitStreaks["habit-cool"]?.shouldCooldown == true)

        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains("habit-cool_initial_daily"), "Expected cooldown initial descriptor")
        #expect(!mock.addedIdentifiers.contains { $0.contains("followup") }, "Cooldown must suppress follow-ups")
    }

    @Test("rescheduleOnForeground with miss recovery adds suggestion to body", ProcessWideStateSerialized())
    @MainActor func missRecoveryBody() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = coverageTodo(
            id: "habit-miss",
            title: "Reading",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        // Record 3+ misses to trigger recovery suggestion
        let today = Date()
        for _ in 0..<3 {
            coordinator.recordHabitMiss(todoId: "habit-miss", on: today)
        }
        #expect(coordinator.habitStreaks["habit-miss"]?.missRecoverySuggestion != nil)

        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        let suggestion = coordinator.habitStreaks["habit-miss"]?.missRecoverySuggestion
        let recoveryBodies = Array(mock.addedBodies.values)
        #expect(!recoveryBodies.isEmpty, "Expected emitted recovery notification")
        #expect(suggestion != nil)
        if let suggestion {
            #expect(recoveryBodies.contains { $0.contains(suggestion) }, "Expected emitted body to contain the recovery suggestion")
        }
    }

    @Test("rescheduleOnForeground enriches body with member name", ProcessWideStateSerialized())
    @MainActor func enrichesBodyWithMemberName() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = coverageTodo(
            id: "enrich-1",
            title: "Vaccination appointment",
            taskType: .dailyRecurringHabit,
            subjectMemberId: "child-1",
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        let member = FamilyMemberInfo(
            id: "child-1",
            name: "Mina",
            role: "child",
            gender: "female",
            isBorn: true,
            birthDate: coverageDate(2022, 3, 15)
        )
        coordinator.todos = [todo]
        coordinator.members = [member]
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedBodies.values.contains { $0.contains("[Mina]") }, "Expected emitted body to contain member name")
    }

    @Test("rescheduleOnForeground replaces a stable identifier when enriched member name changes", ProcessWideStateSerialized())
    @MainActor func replacesRequestWhenEnrichedMemberNameChanges() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let identifier = "enrich-refresh_initial_daily"
        let todo = coverageTodo(
            id: "enrich-refresh",
            title: "Practice reading",
            taskType: .dailyRecurringHabit,
            subjectMemberId: "child-1",
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = [
            FamilyMemberInfo(
                id: "child-1",
                name: "Mina",
                role: "child",
                gender: "female",
                isBorn: true,
                birthDate: coverageDate(2022, 3, 15)
            )
        ]

        try await awaitForegroundReschedule(coordinator)

        let initialBody = try #require(mock.addedBodies[identifier])
        #expect(initialBody.contains("[Mina]"))

        mock.removedIdentifiers.removeAll()
        try await awaitForegroundReschedule(coordinator)

        #expect(mock.removedIdentifiers.isEmpty)
        #expect(mock.addHistory.filter { $0 == identifier }.count == 1)

        coordinator.members = [
            FamilyMemberInfo(
                id: "child-1",
                name: "Nora",
                role: "child",
                gender: "female",
                isBorn: true,
                birthDate: coverageDate(2022, 3, 15)
            )
        ]
        try await awaitForegroundReschedule(coordinator)

        let replacementBody = try #require(mock.addedBodies[identifier])
        #expect(mock.removedIdentifiers.contains(identifier))
        #expect(mock.addHistory.filter { $0 == identifier }.count == 2)
        #expect(replacementBody.contains("[Nora]"))
        #expect(replacementBody != initialBody)
    }

}
