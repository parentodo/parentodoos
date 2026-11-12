import SwiftUI
import Testing
@testable import Parentodo

@Suite("TodoEditSheet Render")
struct TodoEditSheetRenderTests {
    private func makeTodo() -> Todo {
        Todo(
            id: "render-custom-todo-1",
            title: "Brush teeth",
            sortOrder: 1,
            windowStart: "2026-11-01",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil,
            memo: "Morning and night",
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test("renders the edit sheet with the current title and memo")
    @MainActor func rendersSheet() {
        let viewModel = TodoEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        let image = RenderTestHelpers.renderHierarchy(TodoEditSheet(viewModel: viewModel))
        #expect(image != nil)
    }

    @Test("renders a validation error")
    @MainActor func rendersValidationError() {
        let viewModel = TodoEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        viewModel.title = "  "
        viewModel.errorMessage = "Enter a Todo title before saving."
        let image = RenderTestHelpers.renderHierarchy(TodoEditSheet(viewModel: viewModel))
        #expect(image != nil)
    }
}
