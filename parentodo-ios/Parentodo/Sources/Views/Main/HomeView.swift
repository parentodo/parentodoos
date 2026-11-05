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
    @State var lifecycleViewModel: TodoLifecycleViewModel
    @State var scheduleEditTodo: Todo?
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
        guideUpdateAlert(completionDateSheet(scheduleEditSheet(lifecycleAlerts(homeList))))
            .sheet(isPresented: $showArchivedTodos) {
                ArchivedTodosView()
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
                Text(AppStrings.localized("home.title", defaultValue: "All Todos"))
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(Color.onboardingHeadingText)
                Spacer()
                if store.hasVisibleHomeTodos {
                    Button {
                        enterSelectionMode()
                    } label: {
                        Text(AppStrings.localized("home.selection.enter", defaultValue: "Select"))
                            .font(.callout.weight(.medium))
                            .foregroundColor(Color.onboardingBodyText)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(
                        AppStrings.localized(
                            "home.accessibility.enter_selection",
                            defaultValue: "Enter selection mode"
                        )
                    )
                    .accessibilityIdentifier("home-select-mode-button")
                }
                if store.hasHomeFilters {
                    Button(AppStrings.localized("home.action.clear", defaultValue: "Clear")) {
                        store.clearHomeFilters()
                    }
                    .font(.callout.weight(.medium))
                    .foregroundColor(Color.onboardingBodyText)
                    .accessibilityLabel(
                        AppStrings.localized("home.accessibility.clear_filters", defaultValue: "Clear todo filters")
                    )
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
                    AppStrings.localized("home.accessibility.filter_todos", defaultValue: "Filter todos")
                )
                Button {
                    showNewTodo = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .parentodoFont(22)
                        .foregroundColor(Color.onboardingBodyText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(AppStrings.localized("home.accessibility.add_todo", defaultValue: "Add todo"))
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
                .accessibilityLabel(AppStrings.localized("archived.open", defaultValue: "Archived todos"))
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

    private var selectionHeader: some View {
        HomeSelectionHeader(
            selectedCount: selectedExistingIds.count,
            onSelectAll: toggleSelectAll,
            onCancel: exitSelectionMode
        )
    }

    private var todoScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: .zero) {
                    AdBannerView()
                        .padding(.horizontal, DSSpacing.screenMarginMd)
                        .padding(.bottom, DSSpacing.componentPaddingYMd)
                    if !store.isLoaded, store.lastError == nil {
                        ProgressView(AppStrings.localized("home.loading", defaultValue: "Loading todos…"))
                            .padding(.vertical, DSSpacing.componentPaddingYMd)
                            .accessibilityIdentifier("home-loading")
                    } else if !store.isLoaded, let loadError = store.lastError {
                        homeLoadError(loadError)
                    } else if !store.hasVisibleHomeTodos {
                        emptyHomeState
                    }
                    notificationTargetRow(proxy)
                    rescheduleSection(proxy)
                    ForEach(store.visibleHomeCategories) { category in
                        VStack(spacing: 0) {
                            timeSection(category, items: store.todosFor(category), proxy: proxy)
                        }
                        .background(Color.onboardingSurfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.card))
                        .padding(.bottom, DSSpacing.sectionGap)
                    }
                }
                .padding(.bottom, HomeViewLayout.listBottomInset)
            }
            .background(Color.parentodoBg)
            .task(id: notificationDeliveryKey) { await deliverNotification(using: proxy) }
            .onTapGesture {
                if expandedTodoId != nil {
                    collapseExpandedTodo()
                }
            }
        }
    }
    @ViewBuilder
    private func rescheduleSection(_ proxy: ScrollViewProxy) -> some View {
        if !store.rescheduleItems.isEmpty {
            RescheduleHeaderView(count: store.rescheduleItems.count, isExpanded: $isRescheduleExpanded)
            if isRescheduleExpanded {
                ForEach(identifiedRows(store.rescheduleItems, sectionPrefix: "reschedule")) { row in
                    HomeTodoRow(
                        todo: row.todo, displayTitle: store.displayTitle(for: row.todo),
                        memberName: store.subjectDisplayName(for: row.todo), rowID: row.id,
                        isExpanded: expandedTodoId == row.todo.id, lifecycleViewModel: lifecycleViewModel,
                        store: store, onExpand: { expandTodo(row.todo.id, scrollTarget: row.id, proxy: proxy) },
                        onScheduleEdit: { scheduleEditTodo = row.todo }, onComplete: completeTodo,
                        onCollapse: collapseExpandedTodo,
                        isSelectionMode: isSelectionMode,
                        isSelected: selectedTodoIds.contains(row.todo.id),
                        onToggleSelect: { toggleSelection(row.todo.id) }
                    )
                    .task(id: notificationDeliveryKey) { acknowledgeVisibleNotification(row.todo) }
                }
            }
        }
    }
}

private extension HomeView {
    @ViewBuilder
    private func timeSection(_ category: TimeCategory, items: [Todo], proxy: ScrollViewProxy) -> some View {
        TimeSectionHeader(category: category, onAdd: { showNewTodo = true }, isAddDisabled: isSelectionMode)
        if !items.isEmpty {
            ForEach(identifiedRows(items, sectionPrefix: category.id)) { row in
                HomeTodoRow(
                    todo: row.todo, displayTitle: store.displayTitle(for: row.todo),
                    memberName: store.subjectDisplayName(for: row.todo), rowID: row.id,
                    isExpanded: expandedTodoId == row.todo.id, lifecycleViewModel: lifecycleViewModel,
                    store: store, onExpand: { expandTodo(row.todo.id, scrollTarget: row.id, proxy: proxy) },
                    onScheduleEdit: { scheduleEditTodo = row.todo }, onComplete: completeTodo,
                    onCollapse: collapseExpandedTodo,
                    isSelectionMode: isSelectionMode,
                    isSelected: selectedTodoIds.contains(row.todo.id),
                    onToggleSelect: { toggleSelection(row.todo.id) }
                )
                .task(id: notificationDeliveryKey) { acknowledgeVisibleNotification(row.todo) }
            }
        }
    }

    private func identifiedRows(_ todos: [Todo], sectionPrefix: String) -> [IdentifiedTodoRow] {
        todos.map { IdentifiedTodoRow(sectionPrefix: sectionPrefix, todo: $0) }
    }
}

extension HomeView {
    func collapseExpandedTodo() {
        withAnimation(.spring()) { expandedTodoId = nil }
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
        }
        if isOpening {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation(.spring()) {
                    proxy.scrollTo(scrollTarget, anchor: .bottom)
                }
            }
        }
    }
}
