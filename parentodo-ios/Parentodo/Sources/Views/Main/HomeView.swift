import SwiftUI

/// Per-row identity wrapper so sibling ForEach blocks in HomeView (reschedule
/// section vs. time-category sections) produce disjoint identities. Previously
/// the LazyVStack relied on `.id(todosRevision)` to force teardown when a todo
/// moved between sibling ForEach blocks, but that destroys scroll position and
/// expansion state on every revision bump. Prefixing each row's identity with
/// its section keeps per-ForEach identities disjoint while letting the parent
/// LazyVStack preserve its own identity across revision bumps.
struct IdentifiedTodoRow: Identifiable {
    let id: String
    let todo: Todo

    init(sectionPrefix: String, todo: Todo) {
        self.id = "\(sectionPrefix):\(todo.renderIdentity)"
        self.todo = todo
    }
}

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

    init(showNewTodo: Binding<Bool>, showFilter: Binding<Bool>) {
        _showNewTodo = showNewTodo
        _showFilter = showFilter
        _lifecycleViewModel = State(initialValue: TodoLifecycleViewModel())
    }

    var body: some View {
        VStack(spacing: 0) {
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
                    let icon = store.hasHomeFilters
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle"
                    Image(systemName: icon)
                        .font(.system(size: 22))
                        .foregroundColor(.parentodoPinkDark)
                }
                .accessibilityLabel(
                    AppStrings.localized("home.accessibility.filter_todos", defaultValue: "Filter todos")
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        AdBannerView()
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)

                        if !store.rescheduleItems.isEmpty {
                            RescheduleHeaderView(
                                count: store.rescheduleItems.count,
                                isExpanded: $isRescheduleExpanded
                            )

                            if isRescheduleExpanded {
                                ForEach(store.rescheduleItems.map {
                                    IdentifiedTodoRow(sectionPrefix: "reschedule", todo: $0)
                                }) { row in
                                    todoRow(
                                        todo: row.todo,
                                        displayTitle: store.displayTitle(for: row.todo),
                                        memberName: store.subjectDisplayName(for: row.todo),
                                        rowID: row.id,
                                        proxy: proxy
                                    )
                                }
                            }
                        }

                        ForEach(HomeViewModel.nonRescheduleCategories) { category in
                            let items = store.todosFor(category)
                            if !items.isEmpty {
                                TimeSectionHeader(
                                    category: category,
                                    onAdd: { showNewTodo = true }
                                )

                                ForEach(items.map {
                                    IdentifiedTodoRow(sectionPrefix: category.id, todo: $0)
                                }) { row in
                                    todoRow(
                                        todo: row.todo,
                                        displayTitle: store.displayTitle(for: row.todo),
                                        memberName: store.subjectDisplayName(for: row.todo),
                                        rowID: row.id,
                                        proxy: proxy
                                    )
                                }
                            }
                        }
                    }
                    .padding(.bottom, 80)
                }
                .background(Color.parentodoBg)
                .onTapGesture {
                    if expandedTodoId != nil {
                        withAnimation(.spring()) { expandedTodoId = nil }
                    }
                }
            }
            .alert(
                AppStrings.localized("home.alert.delete.title", defaultValue: "Delete Todo"),
                isPresented: Binding(
                    get: { lifecycleViewModel.isSoftDeleteConfirmationPresented },
                    set: { isPresented in
                        if !isPresented {
                            lifecycleViewModel.cancelSoftDeleteConfirmation()
                        }
                    }
                )
            ) {
                Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                    lifecycleViewModel.cancelSoftDeleteConfirmation()
                }
                Button(AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete"), role: .destructive) {
                    withAnimation(.spring()) { expandedTodoId = nil }
                    lifecycleViewModel.confirmSoftDelete(store: store)
                }
            } message: {
                Text(
                    AppStrings.localized(
                        "home.alert.delete.message",
                        defaultValue: "Moves the selected todo to deleted todos."
                    )
                )
            }
            .alert(
                AppStrings.localized("home.alert.permanent_delete.title", defaultValue: "Permanent Delete"),
                isPresented: Binding(
                    get: { lifecycleViewModel.isPermanentDeleteConfirmationPresented },
                    set: { isPresented in
                        if !isPresented {
                            lifecycleViewModel.cancelPermanentDeleteConfirmation()
                        }
                    }
                )
            ) {
                Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                    lifecycleViewModel.cancelPermanentDeleteConfirmation()
                }
                Button(
                    AppStrings.localized("home.lifecycle.permanent_delete", defaultValue: "Permanent Delete"),
                    role: .destructive
                ) {
                    withAnimation(.spring()) { expandedTodoId = nil }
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
            .alert(
                AppStrings.localized("home.alert.error.title", defaultValue: "Lifecycle Error"),
                isPresented: Binding(
                    get: { lifecycleViewModel.errorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            lifecycleViewModel.errorMessage = nil
                        }
                    }
                )
            ) {
                Button(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"), role: .cancel) {
                    lifecycleViewModel.errorMessage = nil
                }
            } message: {
                Text(lifecycleViewModel.errorMessage ?? "")
            }
            .sheet(item: $scheduleEditTodo) { todo in
                ScheduleEditSheet(
                    viewModel: ScheduleEditViewModel(todo: todo, store: store)
                )
            }
            .alert(
                AppStrings.localized("home.alert.guide_update.title", defaultValue: "Guide Update"),
                isPresented: Binding(
                    get: { store.guideUpgradeNotice != nil },
                    set: { isPresented in
                        if !isPresented { store.guideUpgradeNotice = nil }
                    }
                )
            ) {
                Button(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"), role: .cancel) {
                    store.guideUpgradeNotice = nil
                }
            } message: {
                Text(store.guideUpgradeNotice ?? "")
            }
        }
        .overlay(alignment: .bottom) {
            if let completionUndoPrompt {
                CompletionUndoToast(
                    todoTitle: completionUndoPrompt.todoTitle,
                    onUndo: { undoCompletedTodo(completionUndoPrompt) },
                    onDismiss: { self.completionUndoPrompt = nil }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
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

    // MARK: - Helpers

    @ViewBuilder
    private func todoRow(
        todo: Todo,
        displayTitle: String,
        memberName: String?,
        rowID: String,
        proxy: ScrollViewProxy
    ) -> some View {
        TodoItemRowFigma(
            todo: todo,
            displayTitle: displayTitle,
            rowID: rowID,
            memberName: memberName,
            isExpanded: expandedTodoId == todo.id,
            deleteTitle: lifecycleViewModel.softDeleteButtonTitle(for: todo),
            archiveTitle: lifecycleViewModel.secondaryLifecycleButtonTitle(for: todo),
            canDelete: todo.status == .deleted
                ? lifecycleViewModel.canRequestPermanentDelete(todo, store: store)
                : lifecycleViewModel.canSoftDelete(todo, store: store),
            canArchive: lifecycleViewModel.canPerformSecondaryLifecycleAction(todo, store: store),
            onExpand: { expandTodo(todo.id, scrollTarget: rowID, proxy: proxy) },
            onScheduleEdit: { scheduleEditTodo = todo },
            onDelete: {
                if todo.status == .deleted {
                    lifecycleViewModel.requestPermanentDeleteConfirmation(for: todo, store: store)
                } else {
                    lifecycleViewModel.requestSoftDeleteConfirmation(for: todo, store: store)
                }
            },
            onArchive: {
                withAnimation(.spring()) { expandedTodoId = nil }
                lifecycleViewModel.performSecondaryLifecycleAction(todo, store: store)
            },
            onComplete: {
                withAnimation(.spring()) { expandedTodoId = nil }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    completeTodo(todo)
                }
            }
        )
    }

    private func completeTodo(_ todo: Todo) {
        let shouldOfferUndo = todo.status == .pending
        store.toggleTodo(todo.id)
        if shouldOfferUndo {
            showCompletionUndo(for: todo)
        }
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

// MARK: - Ad Banner Placeholder

struct AdBannerView: View {
    var body: some View {
        if let bannerImage = ImageAsset.adBanner.image {
            bannerImage
                .resizable()
                .scaledToFill()
                .frame(height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.85, green: 0.88, blue: 0.92),
                                Color(red: 0.9, green: 0.92, blue: 0.95)
                            ],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .frame(height: 80)

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AppStrings.localized("home.ad.label", defaultValue: "AD"))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.secondary)
                        Text(AppStrings.localized("home.ad.copy", defaultValue: "Supporting your safe family trips."))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.primary.opacity(0.8))
                    }
                    .padding(.leading, 16)

                    Spacer()

                    Image(systemName: "car.fill")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.5))
                        .padding(.trailing, 16)
                }
            }
        }
    }
}

// MARK: - Reschedule Header (collapsible)

struct RescheduleHeaderView: View {
    let count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Text(AppStrings.localized("home.rescheduled.title", defaultValue: "Rescheduled"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.primary)

                Text("\(count)")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.primary.opacity(0.6))

                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary.opacity(0.4))

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.white)
        }
        .accessibilityIdentifier("home-reschedule-header")

        Divider().padding(.leading, 16)
    }
}

// MARK: - Time Section Header (matching Figma: "今日 10/16 水" + pink add button)

struct TimeSectionHeader: View {
    let category: TimeCategory
    let onAdd: () -> Void

    var body: some View {
        HStack {
            Text(category.displayName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.primary)

            if let dateLabel = category.dateLabel {
                Text(dateLabel)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(.primary)
            }

            Spacer()

            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.parentodoPinkDark)
            }
            .accessibilityLabel(AppStrings.localized("home.accessibility.add_todo", defaultValue: "Add todo"))
            .accessibilityIdentifier("home-add-todo-button")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.white)

        Divider().padding(.leading, 16)
    }
}

// MARK: - Todo Item Row (Figma-matched)

struct TodoItemRowFigma: View {
    let todo: Todo
    var displayTitle: String?
    let rowID: String
    let memberName: String?
    var isExpanded: Bool = false
    var deleteTitle = AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete")
    var archiveTitle = AppStrings.localized("home.lifecycle.archive", defaultValue: "Archive")
    var canDelete: Bool = true
    var canArchive: Bool = true
    var onExpand: (() -> Void)?
    var onScheduleEdit: (() -> Void)?
    var onDelete: (() -> Void)?
    var onArchive: (() -> Void)?
    var onComplete: (() -> Void)?

    private var isCompleted: Bool { todo.status == .done }

    var body: some View {
        VStack(spacing: 0) {
            // Row content: left area (panel toggle) + right area (schedule edit)
            HStack(spacing: 12) {
                // Left area: status + title — taps toggle panel
                HStack(spacing: 12) {
                    Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(isCompleted ? .parentodoPinkDark : .gray.opacity(0.3))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayTitle ?? todo.title)
                            .font(.system(size: 16))
                            .foregroundColor(isCompleted ? .secondary : .primary)
                            .strikethrough(isCompleted)
                            .lineLimit(1)

                        if let name = memberName {
                            Text(name)
                                .font(.system(size: 12))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onExpand?()
                }

                // Right area: window date — taps open schedule edit
                Text(WindowDisplayFormatter.format(
                    windowStart: todo.windowStart,
                    windowEnd: todo.windowEnd,
                    precision: todo.precision
                ))
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .onTapGesture {
                    onScheduleEdit?()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.white)
            .accessibilityLabel(displayTitle ?? todo.title)
            .accessibilityHint(
                isExpanded
                    ? AppStrings.localized(
                        "home.accessibility.row.collapse_hint",
                        defaultValue: "Expanded. Double tap to collapse."
                    )
                    : AppStrings.localized("home.accessibility.row.expand_hint", defaultValue: "Double tap to expand.")
            )

            // Expansion panel (conditional)
            if isExpanded {
                TodoExpansionPanelView(
                    memo: todo.memo,
                    deleteTitle: deleteTitle,
                    canDelete: canDelete,
                    archiveTitle: archiveTitle,
                    canArchive: canArchive,
                    onDelete: { onDelete?() },
                    onArchive: { onArchive?() },
                    onComplete: { onComplete?() }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider().padding(.leading, isExpanded ? 16 : 64)
        }
        .id(rowID)
        .accessibilityIdentifier("todo-row-\(todo.id)")
    }
}
