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

    init(showNewTodo: Binding<Bool>, showFilter: Binding<Bool>) {
        _showNewTodo = showNewTodo
        _showFilter = showFilter
        _lifecycleViewModel = State(initialValue: TodoLifecycleViewModel())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("All Todos")
                    .font(.system(size: 22, weight: .bold))

                Spacer()

                // TODO: Wire FilterView selections to FamilyDataStore
                // Filter button hidden until FilterView is functional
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
            .alert("할 일 삭제", isPresented: Binding(
                get: { lifecycleViewModel.isSoftDeleteConfirmationPresented },
                set: { isPresented in
                    if !isPresented {
                        lifecycleViewModel.cancelSoftDeleteConfirmation()
                    }
                }
            )) {
                Button("취소", role: .cancel) {
                    lifecycleViewModel.cancelSoftDeleteConfirmation()
                }
                Button("삭제", role: .destructive) {
                    withAnimation(.spring()) { expandedTodoId = nil }
                    lifecycleViewModel.confirmSoftDelete(store: store)
                }
            } message: {
                Text("선택한 할일을 삭제한 할일로 옮깁니다.")
            }
            .alert("영구 삭제", isPresented: Binding(
                get: { lifecycleViewModel.isPermanentDeleteConfirmationPresented },
                set: { isPresented in
                    if !isPresented {
                        lifecycleViewModel.cancelPermanentDeleteConfirmation()
                    }
                }
            )) {
                Button("취소", role: .cancel) {
                    lifecycleViewModel.cancelPermanentDeleteConfirmation()
                }
                Button("영구 삭제", role: .destructive) {
                    withAnimation(.spring()) { expandedTodoId = nil }
                    lifecycleViewModel.confirmPermanentDelete(store: store)
                }
            } message: {
                Text("선택한 삭제된 할일을 영구적으로 삭제합니다.")
            }
            .alert("Lifecycle Error", isPresented: Binding(
                get: { lifecycleViewModel.errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        lifecycleViewModel.errorMessage = nil
                    }
                }
            )) {
                Button("확인", role: .cancel) {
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
        memberName: String?,
        rowID: String,
        proxy: ScrollViewProxy
    ) -> some View {
        TodoItemRowFigma(
            todo: todo,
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
                    store.toggleTodo(todo.id)
                }
            }
        )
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
                        Text("AD")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.secondary)
                        Text("Supporting your safe family trips.")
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
                Text("Rescheduled")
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
            .accessibilityLabel("Add todo")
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
    let rowID: String
    let memberName: String?
    var isExpanded: Bool = false
    var deleteTitle = "삭제"
    var archiveTitle = "보관"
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
                        Text(todo.title)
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
            .accessibilityLabel(todo.title)
            .accessibilityHint(
                isExpanded
                    ? "Expanded. Double tap to collapse."
                    : "Double tap to expand."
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

// MARK: - Todo Expansion Panel

struct TodoExpansionPanelView: View {
    let memo: String?
    let deleteTitle: String
    let canDelete: Bool
    let archiveTitle: String
    let canArchive: Bool
    let onDelete: () -> Void
    let onArchive: () -> Void
    let onComplete: () -> Void
    @State private var showCheckAnimation = false

    var body: some View {
        VStack(spacing: 12) {
            // Photo placeholder (always visible)
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6]))
                .foregroundColor(.gray.opacity(0.4))
                .frame(height: 120)
                .overlay {
                    Image(systemName: "photo")
                        .font(.system(size: 28))
                        .foregroundColor(.gray.opacity(0.3))
                }

            // Memo (only if exists)
            if let memo, !memo.isEmpty {
                Text(memo)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Action buttons
            HStack(spacing: 12) {
                Button(action: onDelete) {
                    Text(deleteTitle)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(canDelete ? .red : .red.opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.red.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .disabled(!canDelete)
                .accessibilityLabel("Delete todo")
                .accessibilityIdentifier("todo-delete-button")

                Button(action: onArchive) {
                    Text(archiveTitle)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(canArchive ? .secondary : .secondary.opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.gray.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .disabled(!canArchive)
                .accessibilityLabel(archiveTitle)
                .accessibilityIdentifier("todo-archive-button")

                Button {
                    withAnimation(.spring()) { showCheckAnimation = true }
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        onComplete()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if showCheckAnimation {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .transition(.scale)
                        }
                        Text("완료")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundColor(.parentodoPinkDark)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.parentodoPinkDark.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityLabel("Complete todo")
                .accessibilityIdentifier("todo-complete-button")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.white)
    }
}
