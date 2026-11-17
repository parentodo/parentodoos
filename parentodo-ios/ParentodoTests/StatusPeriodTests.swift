import Testing
import Foundation
@testable import Parentodo

// MARK: - Period filter regression (High #4)

@MainActor
@Suite("StatusPeriod filter — FamilyDataStore")
struct StatusPeriodFilterTests {

    private func makeTodo(id: String, windowStart: String, status: TodoStatus = .pending) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            title: "T",
            scheduleRule: nil,
            sortOrder: 0,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private func dateString(byAddingDays days: Int) -> String {
        let cal = Calendar.current
        let date = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date()))!
        return String(
            format: "%04d-%02d-%02d",
            cal.component(.year, from: date),
            cal.component(.month, from: date),
            cal.component(.day, from: date)
        )
    }

    @Test("period filter differentiates: thisWeek shows subset of all")
    func periodFilterChangesCount() {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )

        // Today — in thisWeek, thisMonth, thisYear, all, whatever the weekday
        let inThisWeek = dateString(byAddingDays: 0)
        // 2 years ago — only in all
        let longAgo = dateString(byAddingDays: -730)

        store.todos = [
            makeTodo(id: "recent", windowStart: inThisWeek, status: .done),
            makeTodo(id: "old", windowStart: longAgo, status: .done)
        ]

        #expect(store.totalCount(for: .all) == 2)
        #expect(store.totalCount(for: .thisWeek) == 1)
        #expect(store.totalCount(for: .thisYear) == 1)

        #expect(store.completedCount(for: .thisWeek) == 1)
        #expect(store.completedCount(for: .all) == 2)

        // switching period changes results
        #expect(store.totalCount(for: .thisWeek) != store.totalCount(for: .all))
        #expect(store.completedCount(for: .thisWeek) != store.completedCount(for: .all))
    }

    @Test("completionRatio respects period boundary")
    func completionRatioByPeriod() {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )

        let inThisWeek = dateString(byAddingDays: 0)
        let longAgo = dateString(byAddingDays: -730)

        store.todos = [
            makeTodo(id: "t1", windowStart: inThisWeek, status: .done),
            makeTodo(id: "t2", windowStart: longAgo, status: .pending)
        ]

        // thisWeek: 1 done / 1 total = 100%
        #expect(store.completionPercentage(for: .thisWeek) == 100)
        // all: 1 done / 2 total = 50%
        #expect(store.completionPercentage(for: .all) == 50)
    }

    @Test("the archived list a Status period opens holds exactly the Todos its row counts")
    func archivedListMatchesRowCount() {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        store.todos = [
            makeTodo(id: "archived-now", windowStart: dateString(byAddingDays: 0), status: .archived),
            makeTodo(id: "archived-old", windowStart: dateString(byAddingDays: -730), status: .archived),
            makeTodo(id: "pending-now", windowStart: dateString(byAddingDays: 0), status: .pending)
        ]

        for period in StatusPeriod.allCases {
            #expect(
                store.archivedTodos(in: period).count == store.statusSummary(for: period).archived,
                "\(period.rawValue)"
            )
        }
        #expect(store.archivedTodos(in: .thisYear).map(\.id) == ["archived-now"])
        #expect(store.archivedTodos(in: .all).map(\.id) == store.archivedTodos.map(\.id))
    }
}

@Suite("StatusPeriod")
struct StatusPeriodTests {

    @Test("all cases have non-empty rawValue")
    func nonEmptyRawValues() {
        for period in StatusPeriod.allCases {
            #expect(!period.rawValue.isEmpty)
        }
    }

    @Test("id matches rawValue")
    func idIsRawValue() {
        for period in StatusPeriod.allCases {
            #expect(period.id == period.rawValue)
        }
    }

    @Test("case count is 4")
    func caseCount() {
        #expect(StatusPeriod.allCases.count == 4)
    }

    @Test("specific case values")
    func specificValues() {
        #expect(StatusPeriod.all.rawValue == "All Time")
        #expect(StatusPeriod.thisYear.rawValue == "This Year")
        #expect(StatusPeriod.thisMonth.rawValue == "This Month")
        #expect(StatusPeriod.thisWeek.rawValue == "This Week")
    }
}


// MARK: - MainTab Additional Tests

@Suite("MainTab Additional")
struct MainTabAdditionalTests {

    @Test("all tabs have distinct rawValues")
    func distinctRawValues() {
        let rawValues = MainTab.allCases.map(\.rawValue)
        let unique = Set(rawValues)
        #expect(rawValues.count == unique.count)
    }

    @Test("all tabs have distinct titles")
    func distinctTitles() {
        let titles = MainTab.allCases.map(\.title)
        let unique = Set(titles)
        #expect(titles.count == unique.count)
    }

    @Test("all tabs have distinct icons")
    func distinctIcons() {
        let icons = MainTab.allCases.map(\.icon)
        let unique = Set(icons)
        #expect(icons.count == unique.count)
    }
}
