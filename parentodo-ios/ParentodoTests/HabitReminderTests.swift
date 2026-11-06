import Testing
import Foundation
@testable import Parentodo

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

@Suite("DailyHabitScheduler.extended")
struct DailyHabitSchedulerExtendedTests {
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
