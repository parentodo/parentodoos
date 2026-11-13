import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) var appState
    @Environment(FamilyDataStore.self) var store
    @Environment(NotificationResponseInbox.self) var notificationInbox
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    let isActive: Bool
    @State var notificationViewModel = HomeNotificationViewModel()
    @Binding var showNewTodo: Bool
    @Binding var showFilter: Bool
    @State var isRescheduleExpanded = false
    @State var expandedTodoId: String?
    @State var expandedRowNeedsBand = false
    @State var scrollMetrics = HomeScrollMetrics()
    @State var lifecycleViewModel: TodoLifecycleViewModel
    @State var scheduleEditTodo: Todo?
    @State var todoEditTodo: Todo?
    @State private var completionUndoPrompt: CompletionUndoPrompt?
    @State var pendingCompletionTodo: Todo?
    @State var showArchivedTodos = false
    @State var isSelectionMode = false
    @State var selectedTodoIds: Set<String> = []

    init(showNewTodo: Binding<Bool>, showFilter: Binding<Bool>, isActive: Bool = true) {
        self.isActive = isActive
        _showNewTodo = showNewTodo
        _showFilter = showFilter
        _lifecycleViewModel = State(initialValue: TodoLifecycleViewModel())
    }

    var body: some View {
        homeScreen
    }

}

private extension HomeView {
    private var homeScreen: some View {
        homeContent
            .overlay(alignment: .bottom) {
                if isSelectionMode {
                    HomeSelectionActionBar(
                        isDisabled: selectedExistingIds.isEmpty,
                        onComplete: completeSelectedTodos,
                        onDelete: deleteSelectedTodos
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("home-selection-action-bar")
                }
                if let completionUndoPrompt {
                    CompletionUndoToast(
                        todoTitle: completionUndoPrompt.todoTitle,
                        onUndo: { undoCompletedTodo(completionUndoPrompt) },
                        onDismiss: { self.completionUndoPrompt = nil }
                    )
                    .padding(.horizontal, DSSpacing.screenMarginMd)
                    .padding(.bottom, DSSpacing.screenMarginMd)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("todo-completion-undo-toast")
                }
            }
            .task {
                if let uid = appState.currentUserUID {
                    await store.loadIfNeeded(uid: uid)
                }
            }
    }
    private var homeContent: some View {
        guideUpdateAlert(todoEditSheet(completionDateSheet(scheduleEditSheet(lifecycleAlerts(homeList)))))
            .sheet(isPresented: $showArchivedTodos) {
                ArchivedTodosView()
                    .analyticsScreen(.sheetArchived)
            }
    }
    private var homeList: some View {
        VStack(spacing: .zero) {
            homeHeader
            todoScrollView
        }
    }
    private var homeHeader: some View {
        HStack {
            if isSelectionMode {
                selectionHeader
            } else {
                Text(AppStrings.home("home.title", defaultValue: "All Todos"))
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(Color.onboardingHeadingText)
                Spacer()
                if store.hasVisibleHomeTodos {
                    Button {
                        enterSelectionMode()
                    } label: {
                        Text(AppStrings.home("home.selection.enter", defaultValue: "Select"))
                            .font(.callout.weight(.medium))
                            .foregroundColor(Color.onboardingBodyText)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(
                        AppStrings.home("home.accessibility.enter_selection", defaultValue: "Enter selection mode")
                    )
                    .accessibilityIdentifier("home-select-mode-button")
                }
                if store.hasHomeFilters {
                    Button(AppStrings.home("home.action.clear", defaultValue: "Clear")) {
                        store.clearHomeFilters()
                    }
                    .font(.callout.weight(.medium))
                    .foregroundColor(Color.onboardingBodyText)
                    .accessibilityLabel(
                        AppStrings.home("home.accessibility.clear_filters", defaultValue: "Clear todo filters")
                    )
                    .accessibilityIdentifier("home-clear-filters-button")
                }
                Button {
                    showFilter = true
                } label: {
                    Image(systemName: filterSystemImage)
                        .parentodoFont(22)
                        .foregroundColor(Color.onboardingBodyText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(
                    AppStrings.home("home.accessibility.filter_todos", defaultValue: "Filter todos")
                )
                .accessibilityIdentifier("home-filter-button")
                Button {
                    showNewTodo = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .parentodoFont(22)
                        .foregroundColor(Color.onboardingBodyText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppStrings.home("home.accessibility.add_todo", defaultValue: "Add todo"))
                .accessibilityIdentifier("home-add-todo-header-button")
                Button {
                    showArchivedTodos = true
                } label: {
                    Image(systemName: "archivebox")
                        .parentodoFont(22)
                        .foregroundColor(Color.onboardingBodyText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppStrings.common("archived.open", defaultValue: "Archived todos"))
                .accessibilityIdentifier("home-archived-button")
            }
        }
        .padding(.horizontal, DSSpacing.screenMarginFrame)
        .padding(.top, DSSpacing.componentPaddingYSm)
        .padding(.bottom, DSSpacing.componentPaddingYMd)
    }
    private var filterSystemImage: String {
        store.hasHomeFilters
            ? "line.3.horizontal.decrease.circle.fill"
            : "line.3.horizontal.decrease.circle"
    }

}

extension HomeView {
    func todoEditSheet<Content: View>(_ content: Content) -> some View {
        content.sheet(item: $todoEditTodo) { todo in
            NewEditView(store: store, todo: todo)
                .accessibilityIdentifier("todo-edit-sheet")
                .analyticsScreen(.sheetTodoEdit)
                .presentationDetents([.large])
        }
    }

    func collapseExpandedTodo() {
        withAnimation(.spring()) {
            expandedTodoId = nil
            expandedRowNeedsBand = false
        }
    }

    func completeTodo(_ todo: Todo) {
        if todo.status == .pending {
            pendingCompletionTodo = todo
        } else {
            store.toggleTodo(todo.id, occurredOn: nil)
        }
    }

    func showCompletionUndo(for todo: Todo) {
        let prompt = CompletionUndoPrompt(todoId: todo.id, todoTitle: store.displayTitle(for: todo))
        withAnimation(.spring()) {
            completionUndoPrompt = prompt
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(voiceOverEnabled ? 45 : 10))
            if completionUndoPrompt?.id == prompt.id {
                withAnimation(.spring()) {
                    completionUndoPrompt = nil
                }
            }
        }
    }

    private func undoCompletedTodo(_ prompt: CompletionUndoPrompt) {
        guard store.todos.first(where: { $0.id == prompt.todoId })?.status == .done else {
            completionUndoPrompt = nil
            return
        }
        store.toggleTodo(prompt.todoId)
        withAnimation(.spring()) {
            completionUndoPrompt = nil
        }
    }

    func expandTodo(_ id: String, scrollTarget: String, proxy: ScrollViewProxy) {
        let isOpening = expandedTodoId != id
        withAnimation(.spring()) {
            expandedTodoId = isOpening ? id : nil
            expandedRowNeedsBand = false
        }
        guard isOpening else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard expandedTodoId == id else { return }
            let metrics = scrollMetrics
            let overflow = metrics.expandedPanelBottom - (metrics.viewportHeight - DSSpacing.screenMarginMd)
            guard overflow > 0 else { return }
            expandedRowNeedsBand = true
            try? await Task.sleep(for: .milliseconds(100))
            guard expandedTodoId == id else { return }
            withAnimation(.spring()) {
                proxy.scrollTo(HomeViewLayout.expandedPanelBottomAnchor(scrollTarget), anchor: .bottom)
            }
        }
    }
}
