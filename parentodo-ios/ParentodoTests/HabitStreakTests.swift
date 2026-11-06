import Testing
import Foundation
@testable import Parentodo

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

@Suite("HabitStreak.extended")
struct HabitStreakExtendedTests {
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
