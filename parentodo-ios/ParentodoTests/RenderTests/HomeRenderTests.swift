import Foundation
import Testing
import SwiftUI
@testable import Parentodo

@Suite("MainTabView Render")
struct MainTabViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let view = MainTabView(
            accountDeletionServiceFactory: AccountDeletionServiceFactory(
                authRepository: auth, userRepository: user, session: MockSession()
            ),
            session: MockSession()
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .main)
        #expect(image != nil)
    }

}

@Suite("HomeView Render")
struct HomeViewRenderTests {
    @Test("renders collapsed reschedule")
    @MainActor func collapsedRender() {
        let showNew = Binding.constant(false)
        let showFilter = Binding.constant(false)
        let appState = AppState()
        let store = FamilyDataStore()
        let view = HomeView(showNewTodo: showNew, showFilter: showFilter)
            .environment(appState)
            .environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}

@Suite("HomeView SubComponents Render")
struct HomeSubComponentsRenderTests {
    @Test("AdBannerView renders")
    @MainActor func adBanner() {
        let view = AdBannerView()
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("RescheduleHeaderView renders collapsed")
    @MainActor func rescheduleCollapsed() {
        let view = RescheduleHeaderView(count: 9, isExpanded: .constant(false))
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("RescheduleHeaderView renders expanded")
    @MainActor func rescheduleExpanded() {
        let view = RescheduleHeaderView(count: 9, isExpanded: .constant(true))
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("TimeSectionHeader renders")
    @MainActor func timeSectionHeader() {
        let view = TimeSectionHeader(category: .today, onAdd: {})
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("TodoItemRowFigma renders")
    @MainActor func todoItemRow() {
        let todo = Todo(
            id: "render-1", guideId: nil,
            title: "Test Todo",
            scheduleRule: nil, sortOrder: 1,
            windowStart: Date().isoDateString, windowEnd: Date().isoDateString,
            precision: .day, dueAt: nil, memo: nil,
            status: .pending, completedAt: nil,
            taskType: nil, createdAt: nil
        )
        let view = TodoItemRowFigma(todo: todo, rowID: "render-row-1", memberName: nil)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("TodoItemRowFigma renders completed item")
    @MainActor func todoItemRowCompleted() {
        let todo = Todo(
            id: "render-2", guideId: nil,
            title: "Done Todo",
            scheduleRule: nil, sortOrder: 1,
            windowStart: Date().isoDateString, windowEnd: Date().isoDateString,
            precision: .day, dueAt: nil, memo: nil,
            status: .done, completedAt: Date(), taskType: nil, createdAt: nil
        )
        let view = TodoItemRowFigma(todo: todo, rowID: "render-row-2", memberName: nil)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("Completion undo toast renders")
    @MainActor func completionUndoToast() {
        let view = CompletionUndoToast(todoTitle: "Done Todo", onUndo: {}, onDismiss: {})
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("Selection action bar renders complete and archive")
    @MainActor func selectionActionBar() {
        let view = HomeSelectionActionBar(isDisabled: false, onComplete: {}, onArchive: {})
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}

@Suite("ContentsView Render")
struct ContentsViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let store = FamilyDataStore()
        let view = ContentsView().environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}

@Suite("FilterView Render")
struct FilterViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let store = FamilyDataStore()
        let view = FilterView().environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}

@Suite("NewEditView Render")
struct NewEditViewRenderTests {
    @Test("renders empty form")
    @MainActor func emptyFormRender() {
        let store = FamilyDataStore()
        let view = NewEditView(store: store).environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}

@Suite("StatusView Render")
struct StatusViewRenderTests {
    @Test("renders default thisMonth period")
    @MainActor func defaultRender() {
        let store = FamilyDataStore()
        let view = StatusView().environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}

@Suite("StatusView SubComponents Render")
struct StatusSubComponentsRenderTests {
    @Test("StatRow renders")
    @MainActor func statRow() {
        let view = StatRow(label: "テスト", value: "10/20")
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("MemberStatRow renders")
    @MainActor func memberStatRow() {
        let view = MemberStatRow(name: "ママ", avatarStyle: .mama, completed: 20, total: 85)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("MemberStatRow renders zero total")
    @MainActor func memberStatRowZero() {
        let view = MemberStatRow(name: "テスト", avatarStyle: .baby, completed: 0, total: 0)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

}
