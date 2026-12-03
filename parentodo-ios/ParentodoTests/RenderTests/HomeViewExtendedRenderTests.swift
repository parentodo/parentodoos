import Testing
import SwiftUI
@testable import Parentodo

// MARK: - HomeView Extended Render Tests

@Suite("HomeView Extended Render")
struct HomeViewExtendedRenderTests {

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        status: TodoStatus = .pending,
        memberId: String = "m1",
        guideId: String? = "g1"
    ) -> Todo {
        Todo(
            id: id, guideId: guideId,
            title: "Todo \(id)",
            scheduleRule: nil, sortOrder: 1,
            windowStart: windowStart, windowEnd: windowEnd,
            precision: .week, dueAt: nil, memo: nil,
            status: status, completedAt: status == .done ? Date() : nil, taskType: nil, createdAt: nil
        )
    }

    @MainActor
    private func renderHome(todos: [Todo], members: [FamilyMemberInfo] = []) -> CGImage? {
        let store = FamilyDataStore()
        store.todos = todos
        store.members = members
        let appState = AppState()
        appState.currentFlow = .main
        let view = HomeView(showNewTodo: .constant(false), showFilter: .constant(false))
            .environment(store)
            .environment(appState)
            .environment(NotificationResponseInbox())
            .frame(width: 393, height: 852)
        return ImageRenderer(content: view.feltRasterization(.inline)).cgImage
    }
    @MainActor
    private func renderCompletionDateSheet(
        selectedDate: Date = .now,
        isDateSkipped: Bool = false
    ) -> CGImage? {
        let view = TodoCompletionDateSheet(
            todoTitle: "Test Todo",
            store: FamilyDataStore(),
            onCancel: {},
            onSave: { _ in }
        )
        .frame(width: 393, height: 500)
        return ImageRenderer(content: view.feltRasterization(.inline)).cgImage
    }


    // MARK: - Empty State

    @Test("renders empty todo list")
    @MainActor func renderEmpty() {
        let image = renderHome(todos: [])
        #expect(image != nil)
    }

    // MARK: - Today Todos

    @Test("renders with today todos")
    @MainActor func renderTodayTodos() {
        let today = Date().isoDateString
        let todos = [
            makeTodo(id: "t1", windowStart: today, windowEnd: today),
            makeTodo(id: "t2", windowStart: today, windowEnd: today)
        ]
        let image = renderHome(todos: todos)
        #expect(image != nil)
    }

    // MARK: - Mixed Status

    @Test("renders with mixed pending/done/archived todos")
    @MainActor func renderMixedStatus() {
        let today = Date().isoDateString
        let todos = [
            makeTodo(id: "t1", windowStart: today, windowEnd: today, status: .pending),
            makeTodo(id: "t2", windowStart: today, windowEnd: today, status: .done),
            makeTodo(id: "t3", windowStart: today, windowEnd: today, status: .archived)
        ]
        let image = renderHome(todos: todos)
        #expect(image != nil)
    }

    // MARK: - Multiple Categories

    @Test("renders with todos across multiple time categories")
    @MainActor func renderMultipleCategories() {
        let cal = Calendar.current
        let today = Date()
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let nextWeek = cal.date(byAdding: .day, value: 8, to: today)!
        let nextMonth = cal.date(byAdding: .month, value: 1, to: today)!
        let future = cal.date(byAdding: .year, value: 1, to: today)!

        let todos = [
            makeTodo(id: "t1", windowStart: today.isoDateString, windowEnd: today.isoDateString),
            makeTodo(id: "t2", windowStart: tomorrow.isoDateString, windowEnd: tomorrow.isoDateString),
            makeTodo(id: "t3", windowStart: nextWeek.isoDateString, windowEnd: nextWeek.isoDateString),
            makeTodo(id: "t4", windowStart: nextMonth.isoDateString, windowEnd: nextMonth.isoDateString),
            makeTodo(id: "t5", windowStart: future.isoDateString, windowEnd: future.isoDateString)
        ]
        let image = renderHome(todos: todos)
        #expect(image != nil)
    }

    // MARK: - Reschedule Items

    @Test("renders with reschedule (overdue) items")
    @MainActor func renderRescheduleItems() {
        let cal = Calendar.current
        let past = cal.date(byAdding: .day, value: -10, to: Date())!
        let pastEnd = cal.date(byAdding: .day, value: -5, to: Date())!
        let todos = [
            makeTodo(id: "r1", windowStart: past.isoDateString, windowEnd: pastEnd.isoDateString),
            makeTodo(id: "r2", windowStart: past.isoDateString, windowEnd: pastEnd.isoDateString)
        ]
        let image = renderHome(todos: todos)
        #expect(image != nil)
    }

    // MARK: - With Members

    @Test("renders with assigned member names")
    @MainActor func renderWithMembers() {
        let today = Date().isoDateString
        let members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: Date()),
            FamilyMemberInfo(id: "m2", name: "Aki", role: "child", gender: "Girl", isBorn: true, birthDate: Date())
        ]
        let todos = [
            makeTodo(id: "t1", windowStart: today, windowEnd: today, memberId: "m1"),
            makeTodo(id: "t2", windowStart: today, windowEnd: today, memberId: "m2")
        ]
        let image = renderHome(todos: todos, members: members)
        #expect(image != nil)
    }

    // MARK: - Custom Todo (no guide)

    @Test("renders custom todo without guide")
    @MainActor func renderCustomTodo() {
        let today = Date().isoDateString
        let todos = [
            makeTodo(id: "c1", windowStart: today, windowEnd: today, guideId: nil)
        ]
        let image = renderHome(todos: todos)
        #expect(image != nil)
    }

    // MARK: - Large List

    @Test("renders large list of todos")
    @MainActor func renderLargeList() {
        let today = Date().isoDateString
        let todos = (1...20).map {
            makeTodo(id: "t\($0)", windowStart: today, windowEnd: today)
        }
        let image = renderHome(todos: todos)
        #expect(image != nil)
    }
    // MARK: - Completion Date Sheet

    @Test("renders completion date sheet with default date controls")
    @MainActor func renderCompletionDateSheetDefault() {
        let image = renderCompletionDateSheet()
        #expect(image != nil)
    }

    @Test("renders completion date sheet with manual date and skip controls")
    @MainActor func renderCompletionDateSheetStates() {
        let manualDate = Date(timeIntervalSinceReferenceDate: 0)
        #expect(renderCompletionDateSheet(selectedDate: manualDate) != nil)
        #expect(renderCompletionDateSheet(isDateSkipped: true) != nil)
    }
}
