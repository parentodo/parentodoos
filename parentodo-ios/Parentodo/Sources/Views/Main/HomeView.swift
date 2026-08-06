import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var store
    @Binding var showNewTodo: Bool
    @Binding var showFilter: Bool
    @State private var isRescheduleExpanded = false
    @State private var expandedTodoId: String?
    @State private var lifecycleViewModel: TodoLifecycleViewModel
    @State private var scheduleEditTodo: Todo?
    @State private var completionUndoPrompt: CompletionUndoPrompt?
    @State private var pendingCompletionTodo: Todo?

    init(showNewTodo: Binding<Bool>, showFilter: Binding<Bool>) {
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
        completionDateSheet(guideUpdateAlert(scheduleEditSheet(lifecycleAlerts(homeList))))
    }
    private var homeList: some View {
        VStack(spacing: .zero) {
            homeHeader
            todoScrollView
        }
    }
    private var homeHeader: some View {
        HStack {
            Text(AppStrings.localized("home.title", defaultValue: "All Todos"))
                .font(.system(size: 22, weight: .bold))
            Spacer()
            if store.hasHomeFilters {
                Button(AppStrings.localized("home.action.clear", defaultValue: "Clear")) {
                    store.clearHomeFilters()
                }
                .font(.callout.weight(.medium))
                .foregroundColor(.parentodoPinkDark)
                .accessibilityLabel(
                    AppStrings.localized("home.accessibility.clear_filters", defaultValue: "Clear todo filters")
                )
            }
            Button {
                showFilter = true
            } label: {
                Image(systemName: filterSystemImage)
                    .font(.system(size: 22))
                    .foregroundColor(.parentodoPinkDark)
            }
            .accessibilityLabel(
                AppStrings.localized("home.accessibility.filter_todos", defaultValue: "Filter todos")
            )
        }
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.top, DSSpacing.componentPaddingYSm)
        .padding(.bottom, DSSpacing.componentPaddingYMd)
    }
    private var filterSystemImage: String {
        store.hasHomeFilters
            ? "line.3.horizontal.decrease.circle.fill"
            : "line.3.horizontal.decrease.circle"
    }

    private var todoScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: .zero) {
                    AdBannerView()
                        .padding(.horizontal, DSSpacing.screenMarginMd)
                        .padding(.bottom, DSSpacing.componentPaddingYMd)
                    rescheduleSection(proxy)
                    ForEach(HomeViewModel.nonRescheduleCategories) { category in
                        timeSection(category, items: store.todosFor(category), proxy: proxy)
                    }
                }
                .padding(.bottom, HomeViewLayout.listBottomInset)
            }
            .background(Color.parentodoBg)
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
                        onCollapse: collapseExpandedTodo
                    )
                }
            }
        }
    }
}
private extension HomeView {
    private func lifecycleAlerts<Content: View>(_ content: Content) -> some View {
        permanentDeleteAlert(softDeleteAlert(content)).alert(
            AppStrings.localized("home.alert.error.title", defaultValue: "Lifecycle Error"),
            isPresented: Binding(
                get: { lifecycleViewModel.errorMessage != nil },
                set: { if !$0 { lifecycleViewModel.errorMessage = nil } }
            )
        ) {
            Button(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"), role: .cancel) {
                lifecycleViewModel.errorMessage = nil
            }
        } message: {
            Text(lifecycleViewModel.errorMessage ?? "")
        }
    }
    private func softDeleteAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.localized("home.alert.delete.title", defaultValue: "Delete Todo"),
            isPresented: Binding(
                get: { lifecycleViewModel.isSoftDeleteConfirmationPresented },
                set: { if !$0 { lifecycleViewModel.cancelSoftDeleteConfirmation() } }
            )
        ) {
            Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                lifecycleViewModel.cancelSoftDeleteConfirmation()
            }
            Button(AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete"), role: .destructive) {
                collapseExpandedTodo()
                lifecycleViewModel.confirmSoftDelete(store: store)
            }
        } message: {
            Text(AppStrings.localized(
                "home.alert.delete.message",
                defaultValue: "Moves the selected todo to deleted todos."
            ))
        }
    }
    private func permanentDeleteAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.localized("home.alert.permanent_delete.title", defaultValue: "Permanent Delete"),
            isPresented: Binding(
                get: { lifecycleViewModel.isPermanentDeleteConfirmationPresented },
                set: { if !$0 { lifecycleViewModel.cancelPermanentDeleteConfirmation() } }
            )
        ) {
            Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                lifecycleViewModel.cancelPermanentDeleteConfirmation()
            }
            Button(
                AppStrings.localized("home.lifecycle.permanent_delete", defaultValue: "Permanent Delete"),
                role: .destructive
            ) {
                collapseExpandedTodo()
                lifecycleViewModel.confirmPermanentDelete(store: store)
            }
        } message: {
            Text(
                AppStrings.localized(
                    "home.alert.permanent_delete.message",
                    defaultValue: "Permanently deletes the selected deleted todo."
                )
            )
        }
    }

    private func scheduleEditSheet<Content: View>(_ content: Content) -> some View {
        content.sheet(item: $scheduleEditTodo) { todo in
            ScheduleEditSheet(viewModel: ScheduleEditViewModel(todo: todo, store: store))
        }
    }
    private func completionDateSheet<Content: View>(_ content: Content) -> some View {
        content.sheet(item: $pendingCompletionTodo) { todo in
            TodoCompletionDateSheet(
                onCancel: { pendingCompletionTodo = nil },
                onSave: { occurredOn in
                    saveCompletion(for: todo, occurredOn: occurredOn)
                    pendingCompletionTodo = nil
                }
            )
        }
    }


    private func guideUpdateAlert<Content: View>(_ content: Content) -> some View {
        content.alert(
            AppStrings.localized("home.alert.guide_update.title", defaultValue: "Guide Update"),
            isPresented: Binding(
                get: { store.guideUpgradeNotice != nil },
                set: { if !$0 { store.guideUpgradeNotice = nil } }
            )
        ) {
            Button(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"), role: .cancel) {
                store.guideUpgradeNotice = nil
            }
        } message: {
            Text(store.guideUpgradeNotice ?? "")
        }
    }
}

private extension HomeView {
    @ViewBuilder
    private func timeSection(_ category: TimeCategory, items: [Todo], proxy: ScrollViewProxy) -> some View {
        if !items.isEmpty {
            TimeSectionHeader(category: category, onAdd: { showNewTodo = true })
            ForEach(identifiedRows(items, sectionPrefix: category.id)) { row in
                HomeTodoRow(
                    todo: row.todo, displayTitle: store.displayTitle(for: row.todo),
                    memberName: store.subjectDisplayName(for: row.todo), rowID: row.id,
                    isExpanded: expandedTodoId == row.todo.id, lifecycleViewModel: lifecycleViewModel,
                    store: store, onExpand: { expandTodo(row.todo.id, scrollTarget: row.id, proxy: proxy) },
                    onScheduleEdit: { scheduleEditTodo = row.todo }, onComplete: completeTodo,
                    onCollapse: collapseExpandedTodo
                )
            }
        }
    }

    private func identifiedRows(_ todos: [Todo], sectionPrefix: String) -> [IdentifiedTodoRow] {
        todos.map { IdentifiedTodoRow(sectionPrefix: sectionPrefix, todo: $0) }
    }
}

private extension HomeView {
    private func collapseExpandedTodo() {
        withAnimation(.spring()) { expandedTodoId = nil }
    }

    private func completeTodo(_ todo: Todo) {
        guard todo.status == .pending else {
            store.toggleTodo(todo.id)
            return
        }
        pendingCompletionTodo = todo
    }

    private func saveCompletion(for todo: Todo, occurredOn: String?) {
        store.toggleTodo(todo.id)
        showCompletionUndo(for: todo)
    }

    private func showCompletionUndo(for todo: Todo) {
        let prompt = CompletionUndoPrompt(todoId: todo.id, todoTitle: store.displayTitle(for: todo))
        withAnimation(.spring()) {
            completionUndoPrompt = prompt
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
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

    private func expandTodo(_ id: String, scrollTarget: String, proxy: ScrollViewProxy) {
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
