import Testing
import Foundation
@testable import Parentodo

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

@Suite("HardLegalScheduler.extended")
struct HardLegalSchedulerExtendedTests {
    private let calendar = Calendar.current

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
            cadence: .once,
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
