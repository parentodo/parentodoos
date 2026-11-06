import Testing
import Foundation
@testable import Parentodo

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

@Suite("PromotionEngine.extended")
struct PromotionEngineExtendedTests {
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
