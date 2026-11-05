import SwiftUI

enum HomeViewLayout {
    static let compactTextSpacing: CGFloat = 2
    static let adHeight: CGFloat = 62
    static let listBottomInset: CGFloat = 80
    static let sectionVerticalInset: CGFloat = 10
    static let todoDateMinimumSize: CGFloat = 44
    static let expandedDividerInset: CGFloat = 64
    static let selectionCircleSize: CGFloat = 24
    static let selectionCircleInset: CGFloat = 14
    static let selectionShift: CGFloat = 32
    static let selectionActionButtonWidth: CGFloat = 154
}

struct IdentifiedTodoRow: Identifiable {
    let id: String
    let todo: Todo

    init(sectionPrefix: String, todo: Todo) {
        id = "\(sectionPrefix):\(todo.renderIdentity)"
        self.todo = todo
    }
}

struct HomeTodoRow: View {
    let todo: Todo
    let displayTitle: String
    let memberName: String?
    let rowID: String
    let isExpanded: Bool
    let lifecycleViewModel: TodoLifecycleViewModel
    let store: FamilyDataStore
    let onExpand: () -> Void
    let onScheduleEdit: () -> Void
    let onComplete: (Todo) -> Void
    let onCollapse: () -> Void
    var isSelectionMode: Bool = false
    var isSelected: Bool = false
    var onToggleSelect: (() -> Void)?

    var body: some View {
        TodoItemRowFigma(
            todo: todo,
            displayTitle: displayTitle,
            rowID: rowID,
            memberName: memberName,
            isExpanded: isExpanded,
            deleteTitle: lifecycleViewModel.softDeleteButtonTitle(for: todo),
            archiveTitle: lifecycleViewModel.secondaryLifecycleButtonTitle(for: todo),
            canDelete: lifecycleViewModel.canSoftDelete(todo, store: store),
            canArchive: lifecycleViewModel.canPerformSecondaryLifecycleAction(todo, store: store),
            onExpand: onExpand,
            onScheduleEdit: onScheduleEdit,
            onDelete: { lifecycleViewModel.requestSoftDeleteConfirmation(for: todo, store: store) },
            onArchive: {
                onCollapse()
                lifecycleViewModel.requestArchiveConfirmation(for: todo)
            },
            onComplete: {
                onCollapse()
                Task { @MainActor [onComplete, todo] in
                    try? await Task.sleep(for: .milliseconds(500))
                    onComplete(todo)
                }
            },
            intervalStatus: store.intervalStatus(for: todo),
            isSaving: store.mutationReadiness(for: todo.id).isSaving,
            isSelectionMode: isSelectionMode,
            isSelected: isSelected,
            onToggleSelect: onToggleSelect
        )
        .disabled(!store.mutationReadiness(for: todo.id).isReady)
    }
}

struct AdBannerView: View {
    var body: some View {
        if let bannerImage = ImageAsset.adBanner.image {
            bannerImage
                .resizable()
                .scaledToFill()
                .frame(height: HomeViewLayout.adHeight)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.card))
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DSRadius.controlMd)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.85, green: 0.88, blue: 0.92), Color(red: 0.9, green: 0.92, blue: 0.95)],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .frame(height: HomeViewLayout.adHeight)
            HStack {
                VStack(alignment: .leading, spacing: HomeViewLayout.compactTextSpacing) {
                    Text(AppStrings.localized("home.ad.label", defaultValue: "AD"))
                        .parentodoFont(10, weight: .bold)
                        .foregroundColor(.secondary)
                    Text(AppStrings.localized("home.ad.copy", defaultValue: "Supporting your safe family trips."))
                        .parentodoFont(14, weight: .medium)
                        .foregroundColor(.primary.opacity(0.8))
                }
                .padding(.leading, DSSpacing.screenMarginMd)
                Spacer()
                Image(systemName: "car.fill")
                    .parentodoFont(28)
                    .foregroundColor(.secondary.opacity(0.5))
                    .padding(.trailing, DSSpacing.screenMarginMd)
            }
        }
    }
}

struct RescheduleHeaderView: View {
    let count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: DSSpacing.gapSm) {
                Text(AppStrings.localized("home.rescheduled.title", defaultValue: "Rescheduled"))
                    .parentodoFont(15, weight: .medium)
                    .foregroundColor(.primary)
                Text("\(count)")
                    .parentodoFont(14, weight: .medium)
                    .foregroundColor(.primary.opacity(0.6))
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .parentodoFont(12, weight: .medium)
                    .foregroundColor(.primary.opacity(0.4))
                Spacer()
            }
            .padding(.horizontal, DSSpacing.screenMarginMd)
            .padding(.vertical, DSSpacing.componentPaddingYMd)
            .background(Color.parentodoCardBg)
        }
        .accessibilityIdentifier("home-reschedule-header")
        Divider().padding(.leading, DSSpacing.screenMarginMd)
    }
}

struct TimeSectionHeader: View {
    let category: TimeCategory
    let onAdd: () -> Void
    var isAddDisabled: Bool = false

    var body: some View {
        HStack {
            Text(category.displayName)
                .font(.zenMaru(14, relativeTo: .subheadline))
                .foregroundColor(Color.onboardingBodyText)
            if let dateLabel = category.dateLabel {
                Text(dateLabel)
                    .font(.zenMaru(14, relativeTo: .subheadline))
                    .foregroundColor(Color.onboardingMutedInk)
            }
            Spacer()
            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .parentodoFont(22)
                    .foregroundColor(isAddDisabled ? Color.onboardingBorder : Color(hex: 0xE64042))
            }
            .disabled(isAddDisabled)
            .accessibilityLabel(AppStrings.localized("home.accessibility.add_todo", defaultValue: "Add todo"))
            .accessibilityIdentifier("home-add-todo-button")
        }
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.vertical, HomeViewLayout.sectionVerticalInset)
        .background(Color.onboardingSurface)
        Divider().padding(.leading, DSSpacing.screenMarginMd)
    }
}

// MARK: - Home selection mode

struct HomeSelectionHeader: View {
    let selectedCount: Int
    let onSelectAll: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.gapSm) {
            Text(AppStrings.format("home.selection.selected_count", defaultValue: "%d selected", selectedCount))
            .font(.zenMaru(20, relativeTo: .title3))
            .foregroundStyle(Color.onboardingHeadingText)
            Spacer()
            selectionHeaderPill(
                title: AppStrings.localized("home.selection.select_all", defaultValue: "Select all"),
                identifier: "home-selection-select-all",
                action: onSelectAll
            )
            selectionHeaderPill(
                title: AppStrings.localized("home.selection.cancel", defaultValue: "Cancel"),
                identifier: "home-selection-cancel",
                action: onCancel
            )
        }
    }

    private func selectionHeaderPill(
        title: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .parentodoFont(12, weight: .medium)
                .foregroundColor(Color.onboardingBodyText)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .frame(height: DSControlHeight.chip)
                .background(Capsule().fill(Color.onboardingFillMuted))
                .contentShape(Capsule())
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

struct HomeSelectionActionBar: View {
    let isDisabled: Bool
    let onComplete: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.gapSm) {
            selectionActionButton(
                title: AppStrings.localized("home.lifecycle.complete", defaultValue: "Complete"),
                identifier: "home-selection-complete",
                action: onComplete
            )
            selectionActionButton(
                title: AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete"),
                identifier: "home-selection-delete",
                action: onDelete
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.bottom, DSSpacing.screenMarginLg)
    }

    private func selectionActionButton(
        title: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.zenMaru(16, relativeTo: .headline))
                .foregroundStyle(
                    isDisabled
                        ? Color.onboardingPrimaryActionDisabledForeground
                        : Color.onboardingPrimaryActionForeground
                )
                .frame(width: HomeViewLayout.selectionActionButtonWidth, height: DSControlHeight.field)
                .background(isDisabled ? Color.onboardingBorder : Color.parentodoPink)
                .clipShape(Capsule())
        }
        .disabled(isDisabled)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

extension HomeView {
    var selectedExistingIds: Set<String> {
        selectedTodoIds.intersection(Set(store.todos.map(\.id)))
    }

    var visibleTodoIds: Set<String> {
        Set(store.rescheduleItems.map(\.id))
            .union(store.visibleHomeCategories.flatMap { store.todosFor($0).map(\.id) })
    }

    func enterSelectionMode() {
        withAnimation(.spring()) {
            isSelectionMode = true
            selectedTodoIds = []
        }
    }

    func exitSelectionMode() {
        withAnimation(.spring()) {
            isSelectionMode = false
            selectedTodoIds = []
        }
    }

    func toggleSelection(_ id: String) {
        withAnimation(.spring()) {
            if selectedTodoIds.contains(id) {
                selectedTodoIds.remove(id)
            } else {
                selectedTodoIds.insert(id)
            }
        }
    }

    func toggleSelectAll() {
        withAnimation(.spring()) {
            selectedTodoIds = selectedExistingIds.count == visibleTodoIds.count ? [] : visibleTodoIds
        }
    }

    func completeSelectedTodos() {
        for todo in store.todos where selectedExistingIds.contains(todo.id) && todo.status == .pending {
            store.toggleTodo(todo.id)
        }
        exitSelectionMode()
    }

    func deleteSelectedTodos() {
        for id in selectedExistingIds {
            store.softDeleteTodo(id)
        }
        exitSelectionMode()
    }
}
