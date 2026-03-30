import Testing
@testable import Parentodo

@Suite("AppFlow")
struct AppFlowTests {

    @Test("all flows are distinct")
    @MainActor func allFlowsDistinct() {
        let flows: [AppState.AppFlow] = [
            .splash, .start, .login, .onboarding, .tutorial, .att, .main
        ]
        for i in 0..<flows.count {
            for j in (i + 1)..<flows.count {
                #expect(flows[i] != flows[j], "\(flows[i]) should not equal \(flows[j])")
            }
        }
    }

    @Test("flow equality is reflexive")
    @MainActor func flowReflexive() {
        let flows: [AppState.AppFlow] = [
            .splash, .start, .login, .onboarding, .tutorial, .att, .main
        ]
        for flow in flows {
            #expect(flow == flow)
        }
    }

    @Test("AppState flow transitions cover complete user journey")
    @MainActor func completeJourney() {
        let state = AppState()
        #expect(state.currentFlow == .splash)

        state.currentFlow = .start
        #expect(state.currentFlow == .start)

        state.currentFlow = .login
        #expect(state.currentFlow == .login)

        state.currentFlow = .onboarding
        #expect(state.currentFlow == .onboarding)

        state.currentFlow = .tutorial
        #expect(state.currentFlow == .tutorial)

        state.currentFlow = .att
        #expect(state.currentFlow == .att)

        state.currentFlow = .main
        #expect(state.currentFlow == .main)
    }

    @Test("AppState can go from main back to login (logout)")
    @MainActor func logoutFlow() {
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "uid"
        state.pendingMagicLinkURL = URL(string: "https://example.com")

        // Simulate logout
        state.pendingMagicLinkURL = nil
        state.currentUserUID = nil
        state.currentFlow = .login

        #expect(state.currentFlow == .login)
        #expect(state.currentUserUID == nil)
        #expect(state.pendingMagicLinkURL == nil)
    }

    @Test("AppState can skip tutorial to main (returning user)")
    @MainActor func returningUser() {
        let state = AppState()
        state.currentFlow = .splash
        // Returning user with existing session goes straight to main
        state.currentFlow = .main
        #expect(state.currentFlow == .main)
    }
}

// MARK: - TimeCategory Additional Tests

@Suite("TimeCategory Additional")
struct TimeCategoryAdditionalTests {

    @Test("all TimeCategory cases have non-empty displayName")
    func allDisplayNames() {
        for category in TimeCategory.allCases {
            #expect(!category.displayName.isEmpty)
        }
    }

    @Test("TimeCategory displayName equals rawValue")
    func displayNameIsRawValue() {
        for category in TimeCategory.allCases {
            #expect(category.displayName == category.rawValue)
        }
    }

    @Test("dateLabel is nil for most categories")
    func dateLabelNilForMost() {
        let categoriesWithoutDate: [TimeCategory] = [
            .reschedule, .thisWeek, .nextWeek, .thisMonth, .nextMonth, .thisYear, .future
        ]
        for category in categoriesWithoutDate {
            #expect(category.dateLabel == nil, "\(category.rawValue) should have nil dateLabel")
        }
    }

    @Test("dateLabel is non-nil for today and tomorrow")
    func dateLabelForTodayTomorrow() {
        #expect(TimeCategory.today.dateLabel != nil)
        #expect(TimeCategory.tomorrow.dateLabel != nil)
    }

    @Test("today dateLabel contains date format")
    func todayDateFormat() {
        let label = TimeCategory.today.dateLabel
        #expect(label != nil)
        #expect(label?.contains("/") == true)
    }

    @Test("TimeCategory case count is 9")
    func caseCount() {
        #expect(TimeCategory.allCases.count == 9)
    }

    @Test("specific rawValues")
    func specificRawValues() {
        #expect(TimeCategory.reschedule.rawValue == "Rescheduled")
        #expect(TimeCategory.today.rawValue == "Today")
        #expect(TimeCategory.tomorrow.rawValue == "Tomorrow")
        #expect(TimeCategory.thisWeek.rawValue == "This Week")
        #expect(TimeCategory.nextWeek.rawValue == "Next Week")
        #expect(TimeCategory.thisMonth.rawValue == "This Month")
        #expect(TimeCategory.nextMonth.rawValue == "Next Month")
        #expect(TimeCategory.thisYear.rawValue == "This Year")
        #expect(TimeCategory.future.rawValue == "Future")
    }
}
