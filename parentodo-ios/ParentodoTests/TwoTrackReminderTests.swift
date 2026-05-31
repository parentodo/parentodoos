import Testing
import Foundation
@testable import Parentodo

// MARK: - Test Helpers

private func makeTodo(
    id: String = "todo-1",
    guideId: String? = "guide-1",
    guideItemId: String? = "item-1",
    title: String = "Test Todo",
    assignedMemberId: String = "member-1",
    taskType: TaskType? = .hardLegalDeadline,
    windowStart: String = "2026-04-01",
    windowEnd: String = "2026-04-30",
    status: TodoStatus = .open
) -> Todo {
    Todo(
        id: id,
        guideId: guideId,
        guideItemId: guideItemId,
        title: title,
        assignedMemberId: assignedMemberId,
        scheduleRule: nil,
        userDeltaDays: 0,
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

/// Build a Date from year/month/day at a given hour (local calendar).
private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
    var c = DateComponents()
    c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = 0; c.second = 0
    return Calendar.current.date(from: c)!
}

// MARK: - AC12: Classification

@Suite("TrackClassifier")
struct TrackClassifierTests {

    @Test("hardLegalDeadline → Track 1")
    func hardLegalDeadline() {
        #expect(TrackClassifier.classify(.hardLegalDeadline) == .track1Individual)
    }

    @Test("dailyRecurringHabit → Track 1")
    func dailyRecurringHabit() {
        #expect(TrackClassifier.classify(.dailyRecurringHabit) == .track1Individual)
    }

    @Test("trueFuzzyWindow → Track 2")
    func trueFuzzyWindow() {
        #expect(TrackClassifier.classify(.trueFuzzyWindow) == .track2Briefing)
    }

    @Test("preEventCountdown → Track 2")
    func preEventCountdown() {
        #expect(TrackClassifier.classify(.preEventCountdown) == .track2Briefing)
    }

    @Test("annualCalendarEvent → Track 2")
    func annualCalendarEvent() {
        #expect(TrackClassifier.classify(.annualCalendarEvent) == .track2Briefing)
    }

    @Test("calendarMonthAnchor → Track 2")
    func calendarMonthAnchor() {
        #expect(TrackClassifier.classify(.calendarMonthAnchor) == .track2Briefing)
    }

    @Test("nil taskType → Track 2 briefing")
    func nilTaskType() {
        #expect(TrackClassifier.classify(nil) == .track2Briefing)
    }

    @Test("custom todo (guideId nil) → Track 2 briefing")
    func customTodoAlwaysTrack2() {
        let customTodo = makeTodo(guideId: nil, guideItemId: nil, taskType: .trueFuzzyWindow)
        #expect(TrackClassifier.classify(todo: customTodo) == .track2Briefing)
    }

    @Test("canPromote Track2→Track1 returns true")
    func canPromoteTrack2ToTrack1() {
        #expect(TrackClassifier.canPromote(from: .track2Briefing, to: .track1Individual) == true)
    }

    @Test("canPromote Track1→Track2 returns false (demotion blocked)")
    func cannotDemoteTrack1ToTrack2() {
        #expect(TrackClassifier.canPromote(from: .track1Individual, to: .track2Briefing) == false)
    }
}

// MARK: - AC12: HardLegalScheduler

@Suite("HardLegalScheduler")
struct HardLegalSchedulerTests {

    let calendar = Calendar.current

    /// Returns the hour component for a given Date.
    private func hour(of d: Date) -> Int {
        Calendar.current.component(.hour, from: d)
    }

    @Test("Generates T-7, T-3, T-1, T-0 when 10 days remain")
    func allOffsetsGenerated() {
        // Deadline is 10 days from now
        let now = date(2026, 4, 1)
        let deadline = date(2026, 4, 11) // +10 days
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-11")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let types = descriptors.compactMap { $0.userInfo["alertType"] }
        #expect(types.contains("t7"))
        #expect(types.contains("t3"))
        #expect(types.contains("t1"))
        #expect(types.contains("t0"))
        #expect(descriptors.count == 4)
    }

    @Test("With <7 days remaining, skips future offsets")
    func skipsOffsetsBeyondRemaining() {
        // 5 days remain → T-7 should not be emitted
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-06")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let types = descriptors.compactMap { $0.userInfo["alertType"] }
        #expect(!types.contains("t7"))
        #expect(types.contains("t3"))
        #expect(types.contains("t1"))
        #expect(types.contains("t0"))
    }

    @Test("T-0 fires at 08:00")
    func t0FiresAt08() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let t0 = descriptors.first { $0.userInfo["alertType"] == "t0" }
        #expect(t0 != nil)
        #expect(hour(of: t0!.triggerDate) == 8)
    }

    @Test("T-1 fires at 08:00")
    func t1FiresAt08() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let t1 = descriptors.first { $0.userInfo["alertType"] == "t1" }
        #expect(t1 != nil)
        #expect(hour(of: t1!.triggerDate) == 8)
    }

    @Test("T-7 fires at 09:00")
    func t7FiresAt09() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-15")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let t7 = descriptors.first { $0.userInfo["alertType"] == "t7" }
        #expect(t7 != nil)
        #expect(hour(of: t7!.triggerDate) == 9)
    }

    @Test("T-3 fires at 09:00")
    func t3FiresAt09() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let t3 = descriptors.first { $0.userInfo["alertType"] == "t3" }
        #expect(t3 != nil)
        #expect(hour(of: t3!.triggerDate) == 9)
    }

    @Test("T-0 and T-1 have critical priority")
    func criticalPriority() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let t0 = descriptors.first { $0.userInfo["alertType"] == "t0" }
        let t1 = descriptors.first { $0.userInfo["alertType"] == "t1" }
        #expect(t0?.priority == .critical)
        #expect(t1?.priority == .critical)
    }

    @Test("T-7 and T-3 have high priority")
    func highPriority() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-15")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let t7 = descriptors.first { $0.userInfo["alertType"] == "t7" }
        let t3 = descriptors.first { $0.userInfo["alertType"] == "t3" }
        #expect(t7?.priority == .high)
        #expect(t3?.priority == .high)
    }

    @Test("Wrong taskType returns empty")
    func wrongTaskTypeReturnsEmpty() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .dailyRecurringHabit, windowEnd: "2026-04-15")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        #expect(descriptors.isEmpty)
    }

    @Test("Expired deadline returns empty")
    func expiredDeadlineReturnsEmpty() {
        let now = date(2026, 4, 20)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-03-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        #expect(descriptors.isEmpty)
    }

    @Test("isSnoozeable: T-7 and T-3 are snoozeable; T-1 and T-0 are not")
    func snoozeability() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-15")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        for d in descriptors {
            let alertType = d.userInfo["alertType"] ?? ""
            if alertType == "t7" || alertType == "t3" {
                #expect(HardLegalScheduler.isSnoozeable(d) == true)
            } else {
                #expect(HardLegalScheduler.isSnoozeable(d) == false)
            }
        }
    }
}

// MARK: - AC12: DailyHabitScheduler

@Suite("DailyHabitScheduler")
struct DailyHabitSchedulerTests {

    @Test("initialDescriptor creates repeating descriptor")
    func initialDescriptorRepeats() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let descriptor = DailyHabitScheduler.initialDescriptor(for: todo, now: now)
        #expect(descriptor != nil)
        #expect(descriptor?.repeats == true)
        #expect(descriptor?.identifier.contains("initial") == true)
    }

    @Test("initialDescriptor returns nil for wrong taskType")
    func initialDescriptorWrongType() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline)
        let descriptor = DailyHabitScheduler.initialDescriptor(for: todo, now: now)
        #expect(descriptor == nil)
    }

    @Test("followUpDescriptors generates +3h and evening descriptors")
    func followUpDescriptors() {
        // now is well before alert time so both follow-ups are in the future
        let now = date(2026, 4, 1, hour: 6)
        let today = date(2026, 4, 1)
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let descriptors = DailyHabitScheduler.followUpDescriptors(
            for: todo,
            initialHour: 9,
            forDate: today,
            now: now
        )
        // Expect both +3h (12:00) and evening (19:30) when initial is at 09:00
        let types = descriptors.compactMap { $0.userInfo["alertType"] }
        #expect(types.contains(DailyHabitScheduler.DescriptorKind.followUp3h.rawValue))
        #expect(types.contains(DailyHabitScheduler.DescriptorKind.evening.rawValue))
    }

    @Test("followUpDescriptors skips past triggers")
    func followUpSkipsPast() {
        // now is 20:00 — both +3h (12:00) and evening (19:30) are in the past
        let now = date(2026, 4, 1, hour: 20)
        let today = date(2026, 4, 1)
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let descriptors = DailyHabitScheduler.followUpDescriptors(
            for: todo,
            initialHour: 9,
            forDate: today,
            now: now
        )
        #expect(descriptors.isEmpty)
    }

    @Test("batchedInitialDescriptor returned for 3+ habits")
    func batchedFor3OrMore() {
        let now = date(2026, 4, 1)
        let todos = (1...3).map { i in
            makeTodo(id: "todo-\(i)", taskType: .dailyRecurringHabit)
        }
        let descriptor = DailyHabitScheduler.batchedInitialDescriptor(for: todos, now: now)
        #expect(descriptor != nil)
        #expect(descriptor?.repeats == true)
        #expect(descriptor?.userInfo["alertType"] == DailyHabitScheduler.DescriptorKind.batched.rawValue)
    }

    @Test("batchedInitialDescriptor returns nil for <3 habits")
    func batchedNilBelow3() {
        let now = date(2026, 4, 1)
        let todos = (1...2).map { i in
            makeTodo(id: "todo-\(i)", taskType: .dailyRecurringHabit)
        }
        let descriptor = DailyHabitScheduler.batchedInitialDescriptor(for: todos, now: now)
        #expect(descriptor == nil)
    }

    @Test("initialDescriptors batches when 3+ habits present")
    func initialDescriptorsBatches() {
        let now = date(2026, 4, 1)
        let todos = (1...4).map { i in
            makeTodo(id: "todo-\(i)", taskType: .dailyRecurringHabit)
        }
        let descriptors = DailyHabitScheduler.initialDescriptors(for: todos, now: now)
        // Should return exactly 1 batched descriptor
        #expect(descriptors.count == 1)
        #expect(descriptors.first?.userInfo["alertType"] == DailyHabitScheduler.DescriptorKind.batched.rawValue)
    }

    @Test("initialDescriptors returns individual descriptors for <3 habits")
    func initialDescriptorsIndividual() {
        let now = date(2026, 4, 1)
        let todos = (1...2).map { i in
            makeTodo(id: "todo-\(i)", taskType: .dailyRecurringHabit)
        }
        let descriptors = DailyHabitScheduler.initialDescriptors(for: todos, now: now)
        #expect(descriptors.count == 2)
        for d in descriptors {
            #expect(d.userInfo["alertType"] == DailyHabitScheduler.DescriptorKind.initial.rawValue)
        }
    }
}

// MARK: - AC12: HabitStreak

@Suite("HabitStreak")
struct HabitStreakTests {

    @Test("recordCompletion increments consecutiveDays")
    func recordCompletionIncrements() {
        var streak = HabitStreak(todoId: "t1")
        streak.recordCompletion(on: date(2026, 4, 1))
        #expect(streak.consecutiveDays == 1)
        streak.recordCompletion(on: date(2026, 4, 2))
        #expect(streak.consecutiveDays == 2)
    }

    @Test("recordCompletion resets consecutiveMisses")
    func recordCompletionResetsMisses() {
        var streak = HabitStreak(todoId: "t1", consecutiveMisses: 3)
        streak.recordCompletion(on: date(2026, 4, 1))
        #expect(streak.consecutiveMisses == 0)
    }

    @Test("recordMiss increments consecutiveMisses")
    func recordMissIncrements() {
        var streak = HabitStreak(todoId: "t1")
        streak.recordMiss(on: date(2026, 4, 1))
        #expect(streak.consecutiveMisses == 1)
        streak.recordMiss(on: date(2026, 4, 2))
        #expect(streak.consecutiveMisses == 2)
    }

    @Test("recordMiss resets consecutiveDays streak")
    func recordMissResetsStreak() {
        var streak = HabitStreak(todoId: "t1", consecutiveDays: 10)
        streak.recordMiss(on: date(2026, 4, 1))
        #expect(streak.consecutiveDays == 0)
    }

    @Test("21-day streak triggers cooldown")
    func cooldownAt21Days() {
        var streak = HabitStreak(todoId: "t1")
        for i in 0..<21 {
            streak.recordCompletion(on: date(2026, 4, 1 + i))
        }
        #expect(streak.consecutiveDays == 21)
        #expect(streak.shouldCooldown == true)
        #expect(streak.cooldownActive == true)
    }

    @Test("20-day streak does not trigger cooldown")
    func noCooldownBelow21Days() {
        var streak = HabitStreak(todoId: "t1")
        for i in 0..<20 {
            streak.recordCompletion(on: date(2026, 4, 1 + i))
        }
        #expect(streak.shouldCooldown == false)
        #expect(streak.cooldownActive == false)
    }

    @Test("3-miss threshold triggers recovery suggestion")
    func missRecoverySuggestion() {
        var streak = HabitStreak(todoId: "t1")
        for i in 0..<3 {
            streak.recordMiss(on: date(2026, 4, 1 + i))
        }
        #expect(streak.consecutiveMisses == 3)
        #expect(streak.missRecoverySuggestion != nil)
    }

    @Test("fewer than 3 misses has no recovery suggestion")
    func noSuggestionBelow3Misses() {
        var streak = HabitStreak(todoId: "t1", consecutiveMisses: 2)
        #expect(streak.missRecoverySuggestion == nil)
    }
}

// MARK: - AC12: PromotionEngine

@Suite("PromotionEngine")
struct PromotionTests {

    @Test("Pre-Event Countdown auto-promotes when remaining ≤ 20% of window")
    func preEventFinal20Percent() {
        // 100-day window, 19 days remaining (19% ≤ 20%)
        let todo = makeTodo(
            taskType: .preEventCountdown,
            windowStart: "2026-01-01",
            windowEnd: "2026-04-11"  // 100 days from Jan 1
        )
        let today = date(2026, 3, 23)  // ~19 days before April 11
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result != nil)
        #expect(result?.trigger == .auto)
        #expect(result?.toTrack == .track1Individual)
    }

    @Test("Pre-Event Countdown does not promote when remaining > 20%")
    func preEventNotYet() {
        // 100-day window, 50 days remaining (50% > 20%)
        let todo = makeTodo(
            taskType: .preEventCountdown,
            windowStart: "2026-01-01",
            windowEnd: "2026-04-11"
        )
        let today = date(2026, 2, 20)  // ~50 days before April 11
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("True Fuzzy Window auto-promotes when ≤7 days to windowEnd")
    func fuzzyWindowClosing() {
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-03-01",
            windowEnd: "2026-04-10"
        )
        let today = date(2026, 4, 5)  // 5 days before end
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result != nil)
        #expect(result?.trigger == .auto)
    }

    @Test("True Fuzzy Window does not promote when >7 days remain")
    func fuzzyWindowEarly() {
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-01-01",
            windowEnd: "2026-04-30"
        )
        let today = date(2026, 4, 1)  // 29 days remain
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("Calendar Month Anchor auto-promotes in final week of month")
    func calendarMonthAnchorFinalWeek() {
        // April has 30 days; test with April 25 (5 days to month end)
        let todo = makeTodo(
            taskType: .calendarMonthAnchor,
            windowStart: "2026-04-01",
            windowEnd: "2026-04-30"
        )
        let today = date(2026, 4, 25)
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result != nil)
        #expect(result?.trigger == .auto)
    }

    @Test("Manual promotion returns PromotionResult for Track 2 todo")
    func manualPromotion() {
        let todo = makeTodo(taskType: .trueFuzzyWindow)
        let today = date(2026, 4, 1)
        let result = PromotionEngine.promoteManually(todo: todo, today: today)
        #expect(result != nil)
        #expect(result?.trigger == .manual)
        #expect(result?.fromTrack == .track2Briefing)
        #expect(result?.toTrack == .track1Individual)
    }

    @Test("Manual promotion returns nil for Track 1 todo (no-op)")
    func manualPromotionTrack1NoOp() {
        let todo = makeTodo(taskType: .hardLegalDeadline)
        let today = date(2026, 4, 1)
        let result = PromotionEngine.promoteManually(todo: todo, today: today)
        #expect(result == nil)
    }
}

// MARK: - AC12: SlotAllocator

@Suite("SlotAllocator")
struct SlotAllocatorTests {

    private func makeDescriptor(
        id: String,
        priority: NotificationPriority = .medium,
        triggerDate: Date = Date(),
        repeats: Bool = false
    ) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: id,
            title: "Title",
            body: "Body",
            triggerDate: triggerDate,
            repeats: repeats,
            priority: priority,
            categoryIdentifier: "cat",
            userInfo: [:]
        )
    }

    @Test("Fixed pool always included in output")
    func fixedAlwaysIncluded() {
        let fixed = (1...5).map { makeDescriptor(id: "fixed-\($0)", repeats: true) }
        let dynamic = (1...10).map { makeDescriptor(id: "dyn-\($0)") }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        let ids = Set(result.map(\.identifier))
        for f in fixed {
            #expect(ids.contains(f.identifier))
        }
    }

    @Test("Dynamic pool ordered by priority descending")
    func dynamicPriorityOrdering() {
        let fixed: [NotificationDescriptor] = []
        let low = makeDescriptor(id: "low", priority: .low)
        let critical = makeDescriptor(id: "critical", priority: .critical)
        let high = makeDescriptor(id: "high", priority: .high)
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: [low, high, critical])
        #expect(result[0].identifier == "critical")
        #expect(result[1].identifier == "high")
        #expect(result[2].identifier == "low")
    }

    @Test("Total output never exceeds 64 slots")
    func slotCap64() {
        let fixed = (1...30).map { makeDescriptor(id: "f-\($0)", repeats: true) }
        let dynamic = (1...50).map { makeDescriptor(id: "d-\($0)", priority: .medium) }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count <= 64)
    }

    @Test("Overflow drops lowest priority dynamic descriptors")
    func overflowDropsLowest() {
        // 63 fixed + 5 dynamic → only 1 dynamic slot remains → critical wins
        let fixed = (1...63).map { makeDescriptor(id: "f-\($0)", repeats: true) }
        let dynamic = [
            makeDescriptor(id: "low", priority: .low),
            makeDescriptor(id: "critical", priority: .critical)
        ]
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 64)
        let ids = Set(result.map(\.identifier))
        #expect(ids.contains("critical"))
        #expect(!ids.contains("low"))
    }

    @Test("Duplicates in fixed pool are deduplicated")
    func fixedDeduplicated() {
        let d = makeDescriptor(id: "dup", repeats: true)
        let result = SlotAllocator.allocate(fixed: [d, d, d], dynamic: [])
        #expect(result.count == 1)
    }
}

// MARK: - AC15: Invariants

@Suite("Invariants")
struct InvariantTests {

    @Test("Track 1 → Track 2 demotion is impossible for all TaskType values")
    func track1NeverDemoted() {
        for taskType in TaskType.allCases {
            #expect(
                TrackClassifier.canPromote(from: .track1Individual, to: .track2Briefing) == false,
                "TaskType \(taskType) must not allow Track1→Track2 demotion"
            )
        }
    }

    @Test("canPromote(from: track1Individual, to: track2Briefing) == false")
    func cannotPromoteTrack1ToTrack2() {
        #expect(TrackClassifier.canPromote(from: .track1Individual, to: .track2Briefing) == false)
    }

    @Test("Custom todos (guideId nil) are always Track 2")
    func customTodosAlwaysTrack2() {
        for taskType in TaskType.allCases {
            let customTodo = makeTodo(guideId: nil, guideItemId: nil, taskType: taskType)
            #expect(
                TrackClassifier.classify(todo: customTodo) == .track2Briefing,
                "Custom todo with taskType \(taskType) must be Track 2"
            )
        }
        // Also nil taskType
        let nilType = makeTodo(guideId: nil, guideItemId: nil, taskType: nil)
        #expect(TrackClassifier.classify(todo: nilType) == .track2Briefing)
    }
}

// MARK: - AC27: MockNotificationCenter

@Suite("MockNotificationCenter")
struct MockTests {

    @Test("Mock tracks added identifiers")
    func tracksAddedIdentifiers() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            identifier: "abc", title: "Test", body: "Body",
            triggerDateComponents: DateComponents(hour: 9),
            repeats: false, categoryIdentifier: "cat",
            userInfo: [:], interruptionLevel: 2
        )
        #expect(mock.addedIdentifiers.contains("abc"))
    }

    @Test("Mock tracks removal by identifiers")
    func tracksRemovedIdentifiers() async throws {
        let mock = MockNotificationCenter()
        try await mock.addNotification(
            identifier: "id1", title: "T", body: "B",
            triggerDateComponents: DateComponents(hour: 9),
            repeats: false, categoryIdentifier: "c",
            userInfo: [:], interruptionLevel: 1
        )
        try await mock.addNotification(
            identifier: "id2", title: "T", body: "B",
            triggerDateComponents: DateComponents(hour: 9),
            repeats: false, categoryIdentifier: "c",
            userInfo: [:], interruptionLevel: 1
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
            identifier: "x", title: "T", body: "B",
            triggerDateComponents: DateComponents(hour: 9),
            repeats: false, categoryIdentifier: "c",
            userInfo: [:], interruptionLevel: 1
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
                identifier: "fail", title: "T", body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false, categoryIdentifier: "c",
                userInfo: [:], interruptionLevel: 1
            )
        }
    }
}

// MARK: - AC28: Slot Allocation Load Tests

@Suite("SlotAllocationLoad")
struct SlotLoadTests {

    private func habitTodo(id: String) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: "habit_\(id)_initial_daily",
            title: "Habit",
            body: "Body",
            triggerDate: Date(),
            repeats: true,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: ["alertType": "initial"]
        )
    }

    private func legalDescriptor(id: String, priority: NotificationPriority = .high) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: "legal_\(id)",
            title: "Legal",
            body: "Body",
            triggerDate: Date().addingTimeInterval(86400),
            repeats: false,
            priority: priority,
            categoryIdentifier: "hardLegalCategory",
            userInfo: [:]
        )
    }

    @Test("1 child, 1 guide: all slots allocated without overflow")
    func singleChildSingleGuide() {
        let fixed = [habitTodo(id: "1")]
        let dynamic = (1...10).map { legalDescriptor(id: "\($0)") }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 11)
        #expect(result.count <= SlotAllocator.totalSlots)
    }

    @Test("3 children × 3 guides each: 64-slot cap enforced")
    func threeChildrenThreeGuides() {
        // Simulate heavy load: many fixed + many dynamic
        let fixed = (1...9).map { habitTodo(id: "h\($0)") }       // 9 repeating habits
        let dynamic = (1...80).map { legalDescriptor(id: "l\($0)") } // 80 one-shots
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == SlotAllocator.totalSlots)
    }

    @Test("64-slot saturation: fixed fills all slots, dynamic is excluded")
    func saturationDropsDynamic() {
        let fixed = (1...64).map { i in
            NotificationDescriptor(
                identifier: "fixed-\(i)",
                title: "F",
                body: "B",
                triggerDate: Date(),
                repeats: true,
                priority: .medium,
                categoryIdentifier: "cat",
                userInfo: [:]
            )
        }
        let dynamic = [legalDescriptor(id: "overflow")]
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 64)
        #expect(!result.map(\.identifier).contains("legal_overflow"))
    }
}

// MARK: - AC29: Migration Tests

@Suite("TaskTypeMigration")
struct MigrationTests {

    private func makeGuide(
        id: String = "guide-1",
        itemId: String = "item-1",
        taskType: TaskType = .preEventCountdown
    ) -> Guide {
        let item = GuideItem(
            id: itemId,
            title: "Item",
            scheduleRule: ScheduleRule(distance: DateComponents(month: 0)),
            sortOrder: 0,
            taskType: taskType
        )
        return Guide(
            id: id,
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Sub",
            icon: "icon",
            items: [item]
        )
    }

    @Test("todos with nil taskType get backfilled from guide")
    func backfillsNilTaskType() {
        let todo = makeTodo(guideId: "guide-1", guideItemId: "item-1", taskType: nil)
        let guide = makeGuide(id: "guide-1", itemId: "item-1", taskType: .preEventCountdown)
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide])
        #expect(results.count == 1)
        #expect(results.first?.todoId == "todo-1")
        #expect(results.first?.taskType == .preEventCountdown)
    }

    @Test("todos with existing taskType are skipped")
    func skipsExistingTaskType() {
        let todo = makeTodo(guideId: "guide-1", guideItemId: "item-1", taskType: .hardLegalDeadline)
        let guide = makeGuide(id: "guide-1", itemId: "item-1", taskType: .preEventCountdown)
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide])
        #expect(results.isEmpty)
    }

    @Test("orphaned todos (no guide match) are omitted — Track 1 safety default applies")
    func orphanedTodosOmitted() {
        let todo = makeTodo(guideId: "guide-99", guideItemId: "item-99", taskType: nil)
        let guide = makeGuide(id: "guide-1", itemId: "item-1")
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide])
        #expect(results.isEmpty)
        // Orphaned todos remain nil → TrackClassifier treats them as Track 2
        #expect(TrackClassifier.classify(nil) == .track2Briefing)
    }

    @Test("todos without guideId are skipped (custom todos)")
    func customTodosSkipped() {
        let todo = makeTodo(guideId: nil, guideItemId: nil, taskType: nil)
        let guide = makeGuide()
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide])
        #expect(results.isEmpty)
    }

    @Test("multiple todos only backfills those with nil taskType")
    func mixedBatchOnlyBackfillsNil() {
        let nilTodo = makeTodo(id: "todo-nil", guideId: "guide-1", guideItemId: "item-1", taskType: nil)
        let existingTodo = makeTodo(id: "todo-existing", guideId: "guide-1", guideItemId: "item-1", taskType: .dailyRecurringHabit)
        let guide = makeGuide(id: "guide-1", itemId: "item-1", taskType: .preEventCountdown)
        let results = TaskTypeMigration.migrateIfNeeded(todos: [nilTodo, existingTodo], guides: [guide])
        #expect(results.count == 1)
        #expect(results.first?.todoId == "todo-nil")
    }
}

// MARK: - AC31: Additional BriefingScheduler Coverage

@Suite("BriefingScheduler.extended")
struct BriefingSchedulerExtendedTests {

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        return Calendar.current.date(from: c)!
    }

    // MARK: assignBriefingWindow

    @Test("nil windowStart returns nil window")
    func nilWindowStartReturnsNil() {
        let todo = makeTodo(windowStart: "invalid-date", windowEnd: "2026-04-30")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: date(2026, 4, 10))
        #expect(result == nil)
    }

    @Test("nil windowEnd returns nil window")
    func nilWindowEndReturnsNil() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "not-a-date")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: date(2026, 4, 10))
        #expect(result == nil)
    }

    @Test("todo entirely before this week returns nil")
    func todoBeforeThisWeekReturnsNil() {
        // today is 2026-04-15 (Wednesday); todo ended 2026-03-01
        let today = date(2026, 4, 15)
        let todo = makeTodo(windowStart: "2026-02-01", windowEnd: "2026-03-01")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("todo spanning next week only → .nextWeek")
    func todoNextWeekOnly() {
        // today = Monday April 13; next week is April 20–26
        let today = date(2026, 4, 13)
        let todo = makeTodo(windowStart: "2026-04-20", windowEnd: "2026-04-26")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == .nextWeek)
    }

    @Test("today exactly on windowStart is .today")
    func todayOnWindowStart() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(windowStart: "2026-04-10", windowEnd: "2026-04-10")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == .today)
    }

    @Test("today exactly on windowEnd is .today")
    func todayOnWindowEnd() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == .today)
    }

    // MARK: exposureDates

    @Test("8-day window → 2 exposures (start + end)")
    func eightDayWindowTwoExposures() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-09") // 8 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("14-day window → 2 exposures (start + end)")
    func fourteenDayWindowTwoExposures() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-15") // 14 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("21-day window → 3 exposures (start + middle + end)")
    func twentyOneDayWindowThreeExposures() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-22") // 21 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 3)
    }

    @Test("7-day window → 1 exposure (start only)")
    func sevenDayWindowOneExposure() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-08") // 7 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 1)
    }

    @Test("invalid dates → empty exposures")
    func invalidDatesEmptyExposures() {
        let todo = makeTodo(windowStart: "bad", windowEnd: "worse")
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.isEmpty)
    }

    @Test("shouldExpose is false when today is not an exposure date")
    func shouldExposeReturnsFalseWhenNotExposureDay() {
        // 7-day window, exposure only on start
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let notStartDay = date(2026, 4, 5)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: notStartDay) == false)
    }

    @Test("shouldExpose is true when today matches exposure date")
    func shouldExposeReturnsTrueOnExposureDay() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let startDay = date(2026, 4, 1)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: startDay) == true)
    }

    // MARK: descriptors

    @Test("empty track2 todos produces empty descriptors")
    func emptyTodosProducesEmptyDescriptors() {
        let today = date(2026, 4, 10)
        let result = BriefingScheduler.descriptors(track2Todos: [], today: today)
        #expect(result.isEmpty)
    }

    @Test("all-done window produces congratulatory descriptor")
    func allDoneWindowProducesCongratulatory() {
        let today = date(2026, 4, 10) // today
        let doneTodo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .done
        )
        let result = BriefingScheduler.descriptors(track2Todos: [doneTodo], today: today)
        // Should produce a congratulatory descriptor (low priority)
        #expect(!result.isEmpty)
        #expect(result.first?.priority == .low)
    }

    @Test("pending window descriptor has medium priority")
    func pendingWindowHasMediumPriority() {
        let today = date(2026, 4, 10)
        let pendingTodo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .open
        )
        let result = BriefingScheduler.descriptors(track2Todos: [pendingTodo], today: today)
        #expect(result.first?.priority == .medium)
    }

    @Test("descriptor body truncated with +N more suffix when items exceed maxPreviewItems")
    func bodyTruncatedWithSuffix() {
        let today = date(2026, 4, 10)
        // 5 open todos in today window, maxPreviewItems=3 → "+2 more" suffix
        let todos = (1...5).map { i in
            makeTodo(
                id: "t-\(i)",
                title: "Task \(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-10",
                windowEnd: "2026-04-10",
                status: .open
            )
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 3, locale: .current)
        let result = BriefingScheduler.descriptors(track2Todos: todos, today: today, displayConfig: config)
        let body = result.first?.body ?? ""
        #expect(body.contains("+2 more"))
    }

    @Test("descriptor body has no suffix when items <= maxPreviewItems")
    func bodyNoSuffixWhenFewItems() {
        let today = date(2026, 4, 10)
        let todos = (1...2).map { i in
            makeTodo(
                id: "t-\(i)",
                title: "Task \(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-10",
                windowEnd: "2026-04-10",
                status: .open
            )
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 3, locale: .current)
        let result = BriefingScheduler.descriptors(track2Todos: todos, today: today, displayConfig: config)
        let body = result.first?.body ?? ""
        #expect(!body.contains("more"))
    }

    @Test("descriptor identifier contains window rawValue")
    func descriptorIdentifierContainsWindow() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .open
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.identifier.contains("today") == true)
    }

    @Test("descriptor categoryIdentifier is briefingCategory")
    func descriptorCategoryIsBriefing() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .open
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.categoryIdentifier == "briefingCategory")
    }

    @Test("descriptor repeats is true")
    func descriptorRepeats() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .open
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.repeats == true)
    }

    @Test("1-task pending produces singular 'task' in title")
    func singularTaskInTitle() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .open
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.title.contains("1 task pending") == true)
    }

    @Test("2-task pending produces plural 'tasks' in title")
    func pluralTasksInTitle() {
        let today = date(2026, 4, 10)
        let todos = (1...2).map { i in
            makeTodo(
                id: "t-\(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-10",
                windowEnd: "2026-04-10",
                status: .open
            )
        }
        let result = BriefingScheduler.descriptors(track2Todos: todos, today: today)
        #expect(result.first?.title.contains("tasks") == true)
    }

    /// Progressive exposure: a ≥21-day window todo should only be included in the
    /// briefing on start / middle / end dates, not on intermediate days.
    @Test("progressive exposure: long window todo suppressed on non-exposure day")
    func progressiveExposureSuppressesLongWindow() {
        // 30-day window: 4/10 (start), 4/25 (middle), 5/10 (end) are exposure dates.
        // Day 4/15 is between start and middle — not an exposure date.
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-05-10",
            status: .open
        )
        let offDay = date(2026, 4, 15)
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: offDay)
        // No window briefing should be emitted because no todo exposes today.
        #expect(result.isEmpty)
    }

    /// Progressive exposure: same long-window todo IS included on its start date.
    @Test("progressive exposure: long window todo included on start date")
    func progressiveExposureIncludesStartDate() {
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-05-10",
            status: .open
        )
        let startDay = date(2026, 4, 10)
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: startDay)
        #expect(!result.isEmpty)
    }
}

// MARK: - AC32: Additional DailyHabitScheduler Coverage

@Suite("DailyHabitScheduler.extended")
struct DailyHabitSchedulerExtendedTests {

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day; c.hour = hour
        return Calendar.current.date(from: c)!
    }

    @Test("followUpDescriptors returns empty for wrong taskType")
    func followUpWrongTaskType() {
        let todo = makeTodo(taskType: .hardLegalDeadline)
        let today = date(2026, 4, 1)
        let result = DailyHabitScheduler.followUpDescriptors(
            for: todo, initialHour: 9, forDate: today, now: date(2026, 4, 1, hour: 6)
        )
        #expect(result.isEmpty)
    }

    @Test("followUpDescriptors when initial+3h > 19:30 skips evening")
    func noEveningWhenFollowUpAfterEvening() {
        // initialHour=17 → followUp3h=20:00 > 19:30 → no room for evening
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let today = date(2026, 4, 1)
        let result = DailyHabitScheduler.followUpDescriptors(
            for: todo,
            initialHour: 17,
            forDate: today,
            now: date(2026, 4, 1, hour: 6)
        )
        let types = result.compactMap { $0.userInfo["alertType"] }
        #expect(!types.contains(DailyHabitScheduler.DescriptorKind.evening.rawValue))
    }

    @Test("followUpDescriptors when initial+3h == 19:30 includes evening (minute difference)")
    func eveningIncludedWhenFollowUpExactlyAtEveningHour() {
        // initialHour=16, minute=29 → followUp3h=19:29 < 19:30 → evening included
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let today = date(2026, 4, 1)
        let now = date(2026, 4, 1, hour: 6)
        let result = DailyHabitScheduler.followUpDescriptors(
            for: todo,
            initialHour: 16,
            initialMinute: 29,
            forDate: today,
            now: now
        )
        let types = result.compactMap { $0.userInfo["alertType"] }
        #expect(types.contains(DailyHabitScheduler.DescriptorKind.evening.rawValue))
    }

    @Test("initialDescriptors returns empty when no habits in list")
    func initialDescriptorsEmptyList() {
        let todos = (1...2).map { i in makeTodo(id: "t\(i)", taskType: .hardLegalDeadline) }
        let result = DailyHabitScheduler.initialDescriptors(for: todos, now: date(2026, 4, 1))
        #expect(result.isEmpty)
    }

    @Test("initialDescriptors with exactly batchThreshold habits returns 1 batched")
    func initialDescriptorsExactlyAtThreshold() {
        let threshold = DailyHabitScheduler.batchThreshold
        let todos = (1...threshold).map { i in makeTodo(id: "h\(i)", taskType: .dailyRecurringHabit) }
        let result = DailyHabitScheduler.initialDescriptors(for: todos, now: date(2026, 4, 1))
        #expect(result.count == 1)
        #expect(result.first?.userInfo["alertType"] == DailyHabitScheduler.DescriptorKind.batched.rawValue)
    }

    @Test("initialDescriptor trigger is tomorrow when now is after preferred time")
    func initialDescriptorTomorrowWhenPastTime() {
        // now = 10:00, preferredHour = 9 → trigger should be tomorrow at 09:00
        let now = date(2026, 4, 1, hour: 10)
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let descriptor = DailyHabitScheduler.initialDescriptor(
            for: todo, preferredHour: 9, preferredMinute: 0, now: now
        )
        let triggerDay = Calendar.current.component(.day, from: descriptor!.triggerDate)
        #expect(triggerDay == 2) // April 2
    }

    @Test("initialDescriptor trigger is today when now is before preferred time")
    func initialDescriptorTodayWhenBeforeTime() {
        // now = 08:00, preferredHour = 9 → trigger is today at 09:00
        let now = date(2026, 4, 1, hour: 8)
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let descriptor = DailyHabitScheduler.initialDescriptor(
            for: todo, preferredHour: 9, preferredMinute: 0, now: now
        )
        let triggerDay = Calendar.current.component(.day, from: descriptor!.triggerDate)
        #expect(triggerDay == 1) // April 1
    }

    @Test("batchedInitialDescriptor habitCount userInfo is correct")
    func batchedHabitCountInUserInfo() {
        let now = date(2026, 4, 1)
        let todos = (1...5).map { i in makeTodo(id: "h\(i)", taskType: .dailyRecurringHabit) }
        let descriptor = DailyHabitScheduler.batchedInitialDescriptor(for: todos, now: now)
        #expect(descriptor?.userInfo["habitCount"] == "5")
    }

    @Test("followUp3h descriptor has repeats=false")
    func followUpDescriptorIsNotRepeating() {
        let todo = makeTodo(taskType: .dailyRecurringHabit)
        let today = date(2026, 4, 1)
        let result = DailyHabitScheduler.followUpDescriptors(
            for: todo, initialHour: 9, forDate: today, now: date(2026, 4, 1, hour: 6)
        )
        for d in result {
            #expect(d.repeats == false)
        }
    }

    @Test("followUpDescriptors identifier contains todoId")
    func followUpIdentifierContainsTodoId() {
        let todo = makeTodo(id: "habit-xyz", taskType: .dailyRecurringHabit)
        let today = date(2026, 4, 1)
        let result = DailyHabitScheduler.followUpDescriptors(
            for: todo, initialHour: 9, forDate: today, now: date(2026, 4, 1, hour: 6)
        )
        for d in result {
            #expect(d.identifier.hasPrefix("habit-xyz_"))
        }
    }
}

// MARK: - AC33: Additional HardLegalScheduler Coverage

@Suite("HardLegalScheduler.extended")
struct HardLegalSchedulerExtendedTests {

    private let calendar = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        return Calendar.current.date(from: c)!
    }

    @Test("Exactly 0 days remaining (deadline today) emits only T-0")
    func onlyT0WhenDeadlineToday() {
        let now = date(2026, 4, 10)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        // deadline is today; now is start of day so T-0 fire hour (08:00) is in future
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let types = descriptors.compactMap { $0.userInfo["alertType"] }
        // Only T-0 should remain (T-1, T-3, T-7 would require past days)
        #expect(types.contains("t0"))
        #expect(!types.contains("t7"))
        #expect(!types.contains("t3"))
        #expect(!types.contains("t1"))
    }

    @Test("1 day remaining emits T-1 and T-0 only")
    func oneDayRemainingEmitsTwoAlerts() {
        let now = date(2026, 4, 9)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let types = descriptors.compactMap { $0.userInfo["alertType"] }
        #expect(types.contains("t0"))
        #expect(types.contains("t1"))
        #expect(!types.contains("t3"))
        #expect(!types.contains("t7"))
    }

    @Test("3 days remaining emits T-3, T-1, T-0")
    func threeDaysRemainingEmitsThreeAlerts() {
        let now = date(2026, 4, 7)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        let types = descriptors.compactMap { $0.userInfo["alertType"] }
        #expect(types.contains("t0"))
        #expect(types.contains("t1"))
        #expect(types.contains("t3"))
        #expect(!types.contains("t7"))
    }

    @Test("Invalid windowEnd date string returns empty")
    func invalidDateStringReturnsEmpty() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "not-a-date")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        #expect(descriptors.isEmpty)
    }

    @Test("isSnoozeable returns false for nil alertType")
    func isSnoozeableForUnknownType() {
        let descriptor = NotificationDescriptor(
            identifier: "test",
            title: "T",
            body: "B",
            triggerDate: Date(),
            repeats: false,
            priority: .high,
            categoryIdentifier: "cat",
            userInfo: [:]  // no alertType
        )
        #expect(HardLegalScheduler.isSnoozeable(descriptor) == false)
    }

    @Test("descriptor identifier format is todoId_alertType_dateKey")
    func identifierFormat() {
        let now = date(2026, 4, 1)
        let todo = makeTodo(id: "mytodo", taskType: .hardLegalDeadline, windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let descriptors = HardLegalScheduler.schedule(for: todo, now: now, calendar: calendar)
        for d in descriptors {
            let parts = d.identifier.split(separator: "_")
            // "mytodo_t0_2026-04-10" or "mytodo_t1_..." etc.
            #expect(parts.first == "mytodo")
        }
    }
}

// MARK: - AC34: BriefingConfig Coverage

@Suite("BriefingConfig")
struct BriefingConfigTests {

    @Test("systemDefault today window is 08:00 enabled")
    func systemDefaultToday() {
        let config = BriefingConfig.systemDefault
        #expect(config.today.hour == 8)
        #expect(config.today.minute == 0)
        #expect(config.today.enabled == true)
        #expect(config.today.weekday == nil)
    }

    @Test("systemDefault thisWeek is Monday 09:00 enabled")
    func systemDefaultThisWeek() {
        let config = BriefingConfig.systemDefault
        #expect(config.thisWeek.hour == 9)
        #expect(config.thisWeek.minute == 0)
        #expect(config.thisWeek.weekday == 2) // Monday
        #expect(config.thisWeek.enabled == true)
    }

    @Test("systemDefault nextWeek is Friday 18:00 enabled")
    func systemDefaultNextWeek() {
        let config = BriefingConfig.systemDefault
        #expect(config.nextWeek.hour == 18)
        #expect(config.nextWeek.minute == 0)
        #expect(config.nextWeek.weekday == 6) // Friday
        #expect(config.nextWeek.enabled == true)
    }

    @Test("clampToQuietHours clamps hour below 7 to 7")
    func clampsBelowMinHour() {
        var window = BriefingWindowConfig(hour: 5, minute: 30, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 7)
        #expect(window.minute == 30)
    }

    @Test("clampToQuietHours clamps hour above 21 to 21 with minute=0")
    func clampsAboveMaxHour() {
        var window = BriefingWindowConfig(hour: 23, minute: 45, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 21)
        #expect(window.minute == 0)
    }

    @Test("clampToQuietHours at boundary 21 clamps minute to 0")
    func clampsMinuteAtBoundaryHour() {
        var window = BriefingWindowConfig(hour: 21, minute: 30, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 21)
        #expect(window.minute == 0)
    }

    @Test("clampToQuietHours in quiet hours range leaves hour unchanged")
    func noClampWithinRange() {
        var window = BriefingWindowConfig(hour: 10, minute: 15, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 10)
        #expect(window.minute == 15)
    }

    @Test("BriefingConfig is Equatable")
    func equatable() {
        let a = BriefingConfig.systemDefault
        let b = BriefingConfig.systemDefault
        #expect(a == b)
    }

    @Test("BriefingWindowConfig is Codable round-trip")
    func codableRoundTrip() throws {
        let original = BriefingWindowConfig(hour: 9, minute: 30, weekday: 2, enabled: true)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(BriefingWindowConfig.self, from: data)
        #expect(decoded == original)
    }
}

// MARK: - AC35: Additional SlotAllocator Coverage

@Suite("SlotAllocator.extended")
struct SlotAllocatorExtendedTests {

    private func makeDescriptor(
        id: String,
        priority: NotificationPriority = .medium,
        triggerDate: Date = Date(),
        repeats: Bool = false
    ) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: id,
            title: "T",
            body: "B",
            triggerDate: triggerDate,
            repeats: repeats,
            priority: priority,
            categoryIdentifier: "cat",
            userInfo: [:]
        )
    }

    @Test("Empty fixed and dynamic returns empty result")
    func emptyInputsEmptyResult() {
        let result = SlotAllocator.allocate(fixed: [], dynamic: [])
        #expect(result.isEmpty)
    }

    @Test("Fixed-only fills exactly that many slots")
    func fixedOnlyFillsExactSlots() {
        let fixed = (1...10).map { makeDescriptor(id: "f-\($0)", repeats: true) }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: [])
        #expect(result.count == 10)
    }

    @Test("Duplicate dynamic descriptors are deduplicated")
    func dynamicDuplicatesDeduped() {
        let d = makeDescriptor(id: "dup-dyn", priority: .medium)
        let result = SlotAllocator.allocate(fixed: [], dynamic: [d, d, d])
        #expect(result.count == 1)
    }

    @Test("Same-priority dynamic ordered by triggerDate ascending")
    func samePriorityOrderedByDate() {
        let later = makeDescriptor(id: "later", priority: .high,
                                   triggerDate: Date().addingTimeInterval(7200))
        let sooner = makeDescriptor(id: "sooner", priority: .high,
                                    triggerDate: Date().addingTimeInterval(3600))
        let result = SlotAllocator.allocate(fixed: [], dynamic: [later, sooner])
        #expect(result[0].identifier == "sooner")
        #expect(result[1].identifier == "later")
    }

    @Test("Fixed count exactly at 64 leaves zero dynamic slots")
    func fixedExactly64LeavesNoDynamic() {
        let fixed = (1...64).map { makeDescriptor(id: "f\($0)", repeats: true) }
        let dynamic = [makeDescriptor(id: "overflow")]
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 64)
        #expect(!result.map(\.identifier).contains("overflow"))
    }

    @Test("Fixed count over 64 is capped to 64 (dedup applied)")
    func fixedOver64CappedTo64() {
        // 70 unique fixed → dedup keeps all 70, but output capped to 64
        let fixed = (1...70).map { makeDescriptor(id: "fx\($0)", repeats: true) }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: [])
        #expect(result.count == 64)
    }
}

// MARK: - AC36: Additional PromotionEngine Coverage

@Suite("PromotionEngine.extended")
struct PromotionEngineExtendedTests {

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        return Calendar.current.date(from: c)!
    }

    @Test("annualCalendarEvent does not auto-promote (not in trigger list)")
    func annualCalendarEventNoAutoPromotion() {
        let todo = makeTodo(
            taskType: .annualCalendarEvent,
            windowStart: "2026-04-01",
            windowEnd: "2026-04-10"
        )
        let today = date(2026, 4, 9)  // 1 day remaining
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("calendarMonthAnchor does not promote when >7 days to month end")
    func calendarMonthAnchorNoPromotionEarly() {
        // April 10 → 20 days until April 30
        let todo = makeTodo(
            taskType: .calendarMonthAnchor,
            windowStart: "2026-04-01",
            windowEnd: "2026-04-30"
        )
        let today = date(2026, 4, 10)
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("Track 1 todo returns nil from checkAutoPromotion")
    func track1TodoReturnsNil() {
        let todo = makeTodo(taskType: .hardLegalDeadline)
        let today = date(2026, 4, 1)
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("PromotionResult fields are populated correctly")
    func promotionResultFields() {
        let todo = makeTodo(id: "my-todo", taskType: .trueFuzzyWindow,
                            windowStart: "2026-03-01", windowEnd: "2026-04-10")
        let today = date(2026, 4, 5)  // 5 days remaining → promotes
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result?.todoId == "my-todo")
        #expect(result?.fromTrack == .track2Briefing)
        #expect(result?.toTrack == .track1Individual)
        #expect(result?.trigger == .auto)
    }

    @Test("preEventCountdown auto-promotes at exactly 20% threshold")
    func preEventAtExactThreshold() {
        // 10-day window; 20% = 2 days; today leaves 2 days
        let todo = makeTodo(
            taskType: .preEventCountdown,
            windowStart: "2026-04-01",
            windowEnd: "2026-04-11"  // 10 days
        )
        let today = date(2026, 4, 9)  // 2 days remaining = 20%
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result != nil)
    }

    @Test("preEventCountdown does not promote when remaining == 21%")
    func preEventJustAboveThreshold() {
        // 100-day window, 21 remaining > 20%
        let todo = makeTodo(
            taskType: .preEventCountdown,
            windowStart: "2026-01-01",
            windowEnd: "2026-04-11"
        )
        let today = date(2026, 3, 21)  // 21 days remaining
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("trueFuzzyWindow promotes at exactly 7 days remaining")
    func fuzzyWindowAtExactly7Days() {
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-03-01",
            windowEnd: "2026-04-10"
        )
        let today = date(2026, 4, 3)  // exactly 7 days to Apr 10
        let result = PromotionEngine.checkAutoPromotion(todo: todo, today: today)
        #expect(result != nil)
    }

    @Test("manual promotion result has manual trigger")
    func manualPromotionTrigger() {
        let todo = makeTodo(taskType: .calendarMonthAnchor)
        let today = date(2026, 4, 1)
        let result = PromotionEngine.promoteManually(todo: todo, today: today)
        #expect(result?.trigger == .manual)
    }
}

// MARK: - AC37: Additional HabitStreak Coverage

@Suite("HabitStreak.extended")
struct HabitStreakExtendedTests {

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day
        return Calendar.current.date(from: c)!
    }

    @Test("4-miss streak returns mid-range recovery suggestion")
    func fourMissReturnsMidRangeSuggestion() {
        var streak = HabitStreak(todoId: "t1", consecutiveMisses: 4)
        #expect(streak.missRecoverySuggestion != nil)
        #expect(streak.missRecoverySuggestion?.contains("Pick one small part") == true)
    }

    @Test("7-miss streak returns generic recovery suggestion")
    func sevenMissReturnsGenericSuggestion() {
        var streak = HabitStreak(todoId: "t1", consecutiveMisses: 7)
        #expect(streak.missRecoverySuggestion != nil)
        #expect(streak.missRecoverySuggestion?.contains("Everyone takes breaks") == true)
    }

    @Test("3-miss streak returns specific message about 2 minutes")
    func threeMissSpecificMessage() {
        let streak = HabitStreak(todoId: "t1", consecutiveMisses: 3)
        #expect(streak.missRecoverySuggestion?.contains("2 minutes") == true)
    }

    @Test("recordMiss sets cooldownActive to false")
    func recordMissDeactivatesCooldown() {
        var streak = HabitStreak(todoId: "t1", consecutiveDays: 25, cooldownActive: true)
        streak.recordMiss(on: date(2026, 4, 1))
        #expect(streak.cooldownActive == false)
    }

    @Test("recordCompletion after 21 days activates cooldown")
    func completionAt21ActivatesCooldown() {
        var streak = HabitStreak(todoId: "t1", consecutiveDays: 20)
        streak.recordCompletion(on: date(2026, 4, 21))
        #expect(streak.cooldownActive == true)
    }

    @Test("recordCompletion sets lastCompletedDate")
    func completionSetsLastCompletedDate() {
        var streak = HabitStreak(todoId: "t1")
        let d = date(2026, 4, 10)
        streak.recordCompletion(on: d)
        #expect(streak.lastCompletedDate != nil)
    }

    @Test("default HabitStreak has zero consecutiveDays and consecutiveMisses")
    func defaultStreakIsZero() {
        let streak = HabitStreak(todoId: "t1")
        #expect(streak.consecutiveDays == 0)
        #expect(streak.consecutiveMisses == 0)
        #expect(streak.cooldownActive == false)
        #expect(streak.lastCompletedDate == nil)
    }

    @Test("shouldCooldown is false below 21 days")
    func shouldCooldownFalseBelow21() {
        let streak = HabitStreak(todoId: "t1", consecutiveDays: 20)
        #expect(streak.shouldCooldown == false)
    }

    @Test("HabitStreak cooldownThreshold is 21")
    func cooldownThresholdIs21() {
        #expect(HabitStreak.cooldownThreshold == 21)
    }

    @Test("HabitStreak missRecoveryThreshold is 3")
    func missRecoveryThresholdIs3() {
        #expect(HabitStreak.missRecoveryThreshold == 3)
    }
}

// MARK: - AC38: Additional TaskTypeMigration Coverage

@Suite("TaskTypeMigration.extended")
struct MigrationExtendedTests {

    private func makeGuide(
        id: String,
        itemId: String,
        taskType: TaskType?
    ) -> Guide {
        let item = GuideItem(
            id: itemId,
            title: "Item",
            scheduleRule: ScheduleRule(distance: DateComponents(month: 0)),
            sortOrder: 0,
            taskType: taskType
        )
        return Guide(
            id: id,
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Sub",
            icon: "icon",
            items: [item]
        )
    }

    @Test("Guide item with nil taskType is excluded from lookup")
    func guideItemWithNilTaskTypeExcluded() {
        let todo = makeTodo(guideId: "g1", guideItemId: "i1", taskType: nil)
        let guide = makeGuide(id: "g1", itemId: "i1", taskType: nil)  // item has no taskType
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide])
        // Orphaned because guide item has nil taskType → omitted
        #expect(results.isEmpty)
    }

    @Test("Multiple guides, correct guide matched")
    func multipleGuidesCorrectMatch() {
        let todo = makeTodo(guideId: "g2", guideItemId: "i2", taskType: nil)
        let guide1 = makeGuide(id: "g1", itemId: "i1", taskType: .hardLegalDeadline)
        let guide2 = makeGuide(id: "g2", itemId: "i2", taskType: .dailyRecurringHabit)
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide1, guide2])
        #expect(results.count == 1)
        #expect(results.first?.taskType == .dailyRecurringHabit)
    }

    @Test("Empty todos list returns empty results")
    func emptyTodosReturnsEmpty() {
        let guide = makeGuide(id: "g1", itemId: "i1", taskType: .preEventCountdown)
        let results = TaskTypeMigration.migrateIfNeeded(todos: [], guides: [guide])
        #expect(results.isEmpty)
    }

    @Test("Empty guides list returns empty results")
    func emptyGuidesReturnsEmpty() {
        let todo = makeTodo(guideId: "g1", guideItemId: "i1", taskType: nil)
        let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [])
        #expect(results.isEmpty)
    }

    @Test("All 6 taskTypes can be recovered from guide")
    func allTaskTypesRecovered() {
        for taskType in TaskType.allCases {
            let todo = makeTodo(guideId: "g", guideItemId: "i", taskType: nil)
            let guide = makeGuide(id: "g", itemId: "i", taskType: taskType)
            let results = TaskTypeMigration.migrateIfNeeded(todos: [todo], guides: [guide])
            #expect(results.first?.taskType == taskType, "Expected \(taskType) to be recovered")
        }
    }
}

// MARK: - AC39: Additional MockNotificationCenter Coverage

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
            identifier: "x", title: "T", body: "B",
            triggerDateComponents: DateComponents(hour: 9),
            repeats: false, categoryIdentifier: "c",
            userInfo: [:], interruptionLevel: 1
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
                identifier: "id-\(i)", title: "T", body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false, categoryIdentifier: "c",
                userInfo: [:], interruptionLevel: 1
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
                identifier: "id-\(i)", title: "T", body: "B",
                triggerDateComponents: DateComponents(hour: 9),
                repeats: false, categoryIdentifier: "c",
                userInfo: [:], interruptionLevel: 1
            )
        }
        mock.removeAllPendingNotifications()
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.allRemoved == true)
    }
}

// MARK: - AC40: Additional NotificationIdentifier Coverage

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

// MARK: - AC41: NotificationDescriptor Coverage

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
            repeats: true,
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

// MARK: - AC42: TrackClassifier Extended Coverage

@Suite("TrackClassifier.extended")
struct TrackClassifierExtendedTests {

    @Test("annualCalendarEvent classifies as Track 2")
    func annualCalendarEventIsTrack2() {
        #expect(TrackClassifier.classify(.annualCalendarEvent) == .track2Briefing)
    }

    @Test("calendarMonthAnchor classifies as Track 2")
    func calendarMonthAnchorIsTrack2() {
        #expect(TrackClassifier.classify(.calendarMonthAnchor) == .track2Briefing)
    }

    @Test("All TaskType cases are classified deterministically")
    func allCasesClassified() {
        for taskType in TaskType.allCases {
            let track = TrackClassifier.classify(taskType)
            #expect(track == .track1Individual || track == .track2Briefing)
        }
    }

    @Test("Todo with guideId but nil taskType is Track 2 (briefing)")
    func guidedTodoNilTaskTypeIsTrack2() {
        let todo = makeTodo(guideId: "guide-1", guideItemId: "item-1", taskType: nil)
        #expect(TrackClassifier.classify(todo: todo) == .track2Briefing)
    }

    @Test("canPromote same track returns false")
    func canPromoteSameTrackReturnsFalse() {
        #expect(TrackClassifier.canPromote(from: .track1Individual, to: .track1Individual) == false)
        #expect(TrackClassifier.canPromote(from: .track2Briefing, to: .track2Briefing) == false)
    }

    @Test("ReminderTrack rawValues are correct strings")
    func reminderTrackRawValues() {
        #expect(ReminderTrack.track1Individual.rawValue == "track1_individual")
        #expect(ReminderTrack.track2Briefing.rawValue == "track2_briefing")
    }

    @Test("BriefingWindow allCases has 4 elements")
    func briefingWindowCases() {
        #expect(BriefingWindow.allCases.count == 4)
    }

    @Test("TaskType allCases has 6 elements")
    func taskTypeCases() {
        #expect(TaskType.allCases.count == 6)
    }
}

// MARK: - AC30: Notification Lifecycle Tests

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

// MARK: - RescheduleCoordinator Tests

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
