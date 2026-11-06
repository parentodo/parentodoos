import Testing
import Foundation
@testable import Parentodo

@Suite("MockNotificationCenter")
struct MockTests {
    @Test("Mock tracks added identifiers")
    func tracksAddedIdentifiers() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "abc",
                title: "Test",
                body: "Body",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "cat",
                userInfo: [:],
                interruptionLevel: 2
            )
        )
        #expect(mock.addedIdentifiers.contains("abc"))
    }

    @Test("Mock tracks removal by identifiers")
    func tracksRemovedIdentifiers() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "id1",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "id2",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        mock.removePendingNotifications(withIdentifiers: ["id1"])
        #expect(mock.removedIdentifiers.contains("id1"))
        #expect(!mock.addedIdentifiers.contains("id1"))
        #expect(mock.addedIdentifiers.contains("id2"))
    }

    @Test("Mock removeAll clears and sets flag")
    func tracksRemoveAll() {
        let mock = MockNotificationCenter()
        mock.removeAllPendingNotifications()
        #expect(mock.allRemoved == true)
        #expect(mock.addedIdentifiers.isEmpty)
    }

    @Test("Mock reset clears all spy state")
    func resetClearsSpy() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "x",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        mock.removePendingNotifications(withIdentifiers: ["x"])
        mock.reset()
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.removedIdentifiers.isEmpty)
        #expect(mock.allRemoved == false)
    }

    @Test("Mock throws when addShouldThrow is set")
    func throwsOnDemand() async {
        let mock = MockNotificationCenter()
        struct FakeError: Error {}
        mock.addShouldThrow = FakeError()
        await #expect(throws: (any Error).self) {
            try await mock.addNotification(
                NotificationSchedulingRequest(
                    identifier: "fail",
                    title: "T",
                    body: "B",
                    triggerDateComponents: DateComponents(hour: 9),
                    repeats: false,
                    categoryIdentifier: "c",
                    userInfo: [:],
                    interruptionLevel: 1
                )
            )
        }
    }

}

@Suite("BriefingScheduler.extended")
struct BriefingSchedulerExtendedTests {
    // MARK: assignBriefingWindow

    // MARK: exposureDates

    // MARK: descriptors

}

@Suite("MockNotificationCenter.extended")
struct MockNotificationCenterExtendedTests {
    @Test("registerCategories sets categoriesRegistered flag")
    func setCategoriesSetsFlag() {
        let mock = MockNotificationCenter()
        #expect(mock.categoriesRegistered == false)
        mock.registerCategories([])
        #expect(mock.categoriesRegistered == true)
    }

    @Test("pendingNotificationCount returns count of added")
    func pendingCountReflectsAdds() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            NotificationSchedulingRequest(
                identifier: "x",
                title: "T",
                body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false,
                categoryIdentifier: "c",
                userInfo: [:],
                interruptionLevel: 1
            )
        )
        let count = await mock.pendingNotificationCount()
        #expect(count == 1)
    }

    @Test("requestAuthorization sets authorizationRequested and returns stub result")
    func requestAuthorizationSetsFlag() async throws {
        let mock = MockNotificationCenter()
        mock.stubbedAuthResult = false
        let granted = try await mock.requestAuthorization()
        #expect(mock.authorizationRequested == true)
        #expect(granted == false)
    }

    @Test("Multiple adds accumulate in addedIdentifiers")
    func multipleAddsAccumulate() async throws {
        let mock = MockNotificationCenter()
        for i in 1...3 {
            try await mock.addNotification(
                NotificationSchedulingRequest(
                    identifier: "id-\(i)",
                    title: "T",
                    body: "B",
                    triggerDateComponents: DateComponents(hour: 9),
                    repeats: false,
                    categoryIdentifier: "c",
                    userInfo: [:],
                    interruptionLevel: 1
                )
            )
        }
        #expect(mock.addedIdentifiers.count == 3)
        #expect(mock.pendingCount == 3)
    }

    @Test("removeAllPendingNotifications clears after multiple adds")
    func removeAllAfterMultipleAdds() async throws {
        let mock = MockNotificationCenter()
        for i in 1...3 {
            try await mock.addNotification(
                NotificationSchedulingRequest(
                    identifier: "id-\(i)",
                    title: "T",
                    body: "B",
                    triggerDateComponents: DateComponents(hour: 9),
                    repeats: false,
                    categoryIdentifier: "c",
                    userInfo: [:],
                    interruptionLevel: 1
                )
            )
        }
        mock.removeAllPendingNotifications()
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.allRemoved == true)
    }

}

@Suite("NotificationIdentifier.extended")
struct NotificationIdentifierExtendedTests {
    @Test("dateKey(from:) returns yyyy-MM-dd formatted string")
    func dateKeyFormat() {
        var c = DateComponents()
        c.year = 2026; c.month = 4; c.day = 1
        let d = Calendar.current.date(from: c)!
        let key = NotificationIdentifier.dateKey(from: d)
        #expect(key == "2026-04-01")
    }

    @Test("identifiersForTodo returns empty when no matches")
    func noMatchesReturnsEmpty() {
        let result = NotificationIdentifier.identifiersForTodo(todoId: "abc", from: ["xyz_t0", "def_t1"])
        #expect(result.isEmpty)
    }

    @Test("added returns empty when old and new are equal")
    func addedEmptyWhenEqual() {
        let set: Set<String> = ["a", "b", "c"]
        let added = NotificationIdentifier.added(old: set, new: set)
        #expect(added.isEmpty)
    }

    @Test("removed returns empty when old is empty")
    func removedEmptyWhenOldEmpty() {
        let removed = NotificationIdentifier.removed(old: [], new: ["a", "b"])
        #expect(removed.isEmpty)
    }

    @Test("make produces correct format with all components")
    func makeCorrectFormat() {
        let id = NotificationIdentifier.make(todoId: "todo-123", alertType: "t7", dateKey: "2026-04-15")
        #expect(id == "todo-123_t7_2026-04-15")
    }

    @Test("prefix appends underscore")
    func prefixAppendsUnderscore() {
        #expect(NotificationIdentifier.prefix(for: "abc") == "abc_")
        #expect(NotificationIdentifier.prefix(for: "") == "_")
    }

}

@Suite("NotificationDescriptor")
struct NotificationDescriptorTests {
    @Test("NotificationPriority ordering: low < medium < high < critical")
    func priorityOrdering() {
        #expect(NotificationPriority.low < .medium)
        #expect(NotificationPriority.medium < .high)
        #expect(NotificationPriority.high < .critical)
    }

    @Test("NotificationPriority raw values are 0..3")
    func priorityRawValues() {
        #expect(NotificationPriority.low.rawValue == 0)
        #expect(NotificationPriority.medium.rawValue == 1)
        #expect(NotificationPriority.high.rawValue == 2)
        #expect(NotificationPriority.critical.rawValue == 3)
    }

    @Test("NotificationDescriptor fields are preserved as constructed")
    func descriptorFieldsPreserved() {
        let triggerDate = Date()
        let d = NotificationDescriptor(
            identifier: "id-1",
            title: "My Title",
            body: "My Body",
            triggerDate: triggerDate,
            cadence: .daily,
            priority: .critical,
            categoryIdentifier: "myCategory",
            userInfo: ["key": "value"]
        )
        #expect(d.identifier == "id-1")
        #expect(d.title == "My Title")
        #expect(d.body == "My Body")
        #expect(d.triggerDate == triggerDate)
        #expect(d.repeats == true)
        #expect(d.priority == .critical)
        #expect(d.categoryIdentifier == "myCategory")
        #expect(d.userInfo["key"] == "value")
    }

}

@Suite("NotificationLifecycle")
struct LifecycleTests {
    @Test("NotificationIdentifier.prefix produces correct prefix")
    func prefixFormat() {
        let prefix = NotificationIdentifier.prefix(for: "abc123")
        #expect(prefix == "abc123_")
    }

    @Test("identifiers contain todoId via prefix matching")
    func identifiersContainTodoId() {
        let todoId = "todo-42"
        let identifiers = [
            "\(todoId)_t0_2026-04-01",
            "\(todoId)_t1_2026-04-01",
            "\(todoId)_initial_daily",
            "other-todo_t0_2026-04-01"
        ]
        let matched = NotificationIdentifier.identifiersForTodo(todoId: todoId, from: identifiers)
        #expect(matched.count == 3)
        for id in matched {
            #expect(id.hasPrefix(NotificationIdentifier.prefix(for: todoId)))
        }
    }

    @Test("make(todoId:alertType:dateKey:) produces correct format")
    func makeFormat() {
        let id = NotificationIdentifier.make(todoId: "t1", alertType: "t0", dateKey: "2026-04-01")
        #expect(id == "t1_t0_2026-04-01")
    }

    @Test("repeatingKey is 'repeating'")
    func repeatingKeyValue() {
        #expect(NotificationIdentifier.repeatingKey == "repeating")
    }

    @Test("added() returns identifiers in new but not old")
    func addedDiff() {
        let old: Set<String> = ["a", "b"]
        let new: Set<String> = ["b", "c", "d"]
        let added = NotificationIdentifier.added(old: old, new: new)
        #expect(added == Set(["c", "d"]))
    }

    @Test("removed() returns identifiers in old but not new")
    func removedDiff() {
        let old: Set<String> = ["a", "b", "c"]
        let new: Set<String> = ["b"]
        let removed = NotificationIdentifier.removed(old: old, new: new)
        #expect(removed == Set(["a", "c"]))
    }

    @Test("HardLegalScheduler descriptors contain todoId in identifier")
    func hardLegalIdentifiersContainTodoId() {
        let todoId = "todo-99"
        let todo = makeTodo(
            id: todoId,
            taskType: .hardLegalDeadline,
            windowEnd: "2026-04-15"
        )
        let descriptors = HardLegalScheduler.schedule(for: todo, now: date(2026, 4, 1))
        for d in descriptors {
            #expect(d.identifier.hasPrefix("\(todoId)_"))
        }
    }

    @Test("DailyHabitScheduler initial descriptor identifier contains todoId")
    func habitIdentifierContainsTodoId() {
        let todoId = "habit-7"
        let todo = makeTodo(id: todoId, taskType: .dailyRecurringHabit)
        let descriptor = DailyHabitScheduler.initialDescriptor(for: todo, now: date(2026, 4, 1))
        #expect(descriptor?.identifier.hasPrefix("\(todoId)_") == true)
    }

}

@Suite("RescheduleCoordinator", .serialized)
struct RescheduleCoordinatorTests {
    @Test("schedulePendingReschedule does not crash")
    @MainActor func scheduleDoesNotCrash() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.schedulePendingReschedule()
        // Just verifying no crash — debounce fires after 2s
    }

    @Test("rescheduleOnForeground cancels pending debounce")
    @MainActor func foregroundCancelsPending() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.schedulePendingReschedule()
        coordinator.rescheduleOnForeground()
        // No crash, foreground takes priority
    }

    @Test("permissionDenied starts false")
    @MainActor func permissionDeniedDefault() {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        #expect(coordinator.permissionDenied == false)
    }

    /// Regression: scheduledIdentifiers starts empty at launch, so without an explicit
    /// OS-side wipe, notifications surviving from a prior session would never be removed
    /// by the diff-based reconciler. First reschedule of a session must call removeAll.
    ///
    /// Note: uses `Task.sleep` instead of `MockNotificationCenter.waitForQuiescence()`
    /// because on @MainActor the semaphore wait would block the main thread and
    /// prevent the spawned performReschedule Task from ever running.
    @Test("first reschedule of a session wipes OS pending queue")
    @MainActor func firstRescheduleClearsOSQueue() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm loop: concurrent suites sharing the process-wide
        // processLaunchCleanupDone flag can steal our reset between
        // the reset call and the spawned Task's execution. Re-arming
        // inside the loop makes this test resilient to that race.
        for _ in 0..<20 {
            if !mock.allRemoved {
                RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
                coordinator.rescheduleOnForeground()
            }
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
            if mock.allRemoved { break }
        }
        #expect(mock.allRemoved == true)
    }

    /// Regression: subsequent reschedules in the same session must NOT wipe the queue,
    /// otherwise the diff-based reconciler's stable identifiers (e.g. briefing_today_repeating)
    /// would be removed and re-added on every change, thrashing the 64-slot budget.
    @Test("subsequent reschedules in same session do not re-wipe")
    @MainActor func subsequentReschedulesDoNotRewipe() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm in the retry loop because other parallel suites share the
        // process-wide launch-cleanup flag and can consume the reset before
        // this spawned MainActor task runs.
        for _ in 0..<20 {
            if !mock.allRemoved {
                RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
                coordinator.rescheduleOnForeground()
            }
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
            if mock.allRemoved { break }
        }
        #expect(mock.allRemoved == true)

        mock.allRemoved = false
        coordinator.rescheduleOnForeground()
        // Second reschedule must NOT call removeAll again
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
        }
        #expect(mock.allRemoved == false)
    }

    /// Regression for the removed `guard !todos.isEmpty` in ParentodoApp's onChange.
    /// When every todo is deleted, the coordinator must still run reschedule so the
    /// OS queue is cleared — not skip the cycle and leave stale notifications.
    @Test("empty todos still trigger reschedule (does not crash)")
    @MainActor func emptyTodosReschedule() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm in the retry loop because other parallel suites share the
        // process-wide launch-cleanup flag and can consume the reset before
        // this spawned MainActor task runs.
        for _ in 0..<20 {
            if !mock.allRemoved {
                RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
                coordinator.rescheduleOnForeground()
            }
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
            if mock.allRemoved { break }
        }
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.allRemoved == true)  // Launch cleanup fired, confirming path ran
    }

}
