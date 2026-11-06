import Testing
import Foundation
@testable import Parentodo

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
        let customTodo = makeTodo(guideId: nil, taskType: .trueFuzzyWindow)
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
            let customTodo = makeTodo(guideId: nil, taskType: taskType)
            #expect(
                TrackClassifier.classify(todo: customTodo) == .track2Briefing,
                "Custom todo with taskType \(taskType) must be Track 2"
            )
        }
        // Also nil taskType
        let nilType = makeTodo(guideId: nil, taskType: nil)
        #expect(TrackClassifier.classify(todo: nilType) == .track2Briefing)
    }

}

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
        let todo = makeTodo(guideId: "guide-1", taskType: nil)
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
