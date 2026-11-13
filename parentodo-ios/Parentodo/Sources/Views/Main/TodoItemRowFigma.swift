import SwiftUI

struct TodoItemRowFigma: View {
    let todo: Todo
    let displayTitle: String?
    let rowID: String
    let memberName: String?
    let isExpanded: Bool
    let deleteTitle: String
    let archiveTitle: String
    let canDelete: Bool
    let canArchive: Bool
    let canEdit: Bool
    let onExpand: (() -> Void)?
    let onScheduleEdit: (() -> Void)?
    let onEdit: (() -> Void)?
    let onDelete: (() -> Void)?
    let onArchive: (() -> Void)?
    let onComplete: (() -> Void)?
    let intervalStatus: IntervalStatus
    let isSaving: Bool
    var isSelectionMode: Bool = false
    var isSelected: Bool = false
    var reservesBottomBand: Bool = false
    var onToggleSelect: (() -> Void)?

    init(todo: Todo, rowID: String, memberName: String?) {
        self.init(
            todo: todo, displayTitle: nil, rowID: rowID, memberName: memberName, isExpanded: false,
            deleteTitle: AppStrings.home("home.lifecycle.delete", defaultValue: "Delete"),
            archiveTitle: AppStrings.home("home.lifecycle.archive", defaultValue: "Archive"),
            canDelete: true, canArchive: true, onExpand: nil, onScheduleEdit: nil,
            onDelete: nil, onArchive: nil, onComplete: nil, intervalStatus: .unknown, isSaving: false,
            isSelectionMode: false, isSelected: false, onToggleSelect: nil
        )
    }

    init(
        todo: Todo, displayTitle: String?, rowID: String, memberName: String?, isExpanded: Bool,
        deleteTitle: String, archiveTitle: String, canDelete: Bool, canArchive: Bool,
        canEdit: Bool = false,
        onExpand: (() -> Void)?, onScheduleEdit: (() -> Void)?, onEdit: (() -> Void)? = nil,
        onDelete: (() -> Void)?,
        onArchive: (() -> Void)?, onComplete: (() -> Void)?, intervalStatus: IntervalStatus,
        isSaving: Bool = false, isSelectionMode: Bool = false, isSelected: Bool = false,
        reservesBottomBand: Bool = false, onToggleSelect: (() -> Void)? = nil
    ) {
        self.todo = todo
        self.displayTitle = displayTitle
        self.rowID = rowID
        self.memberName = memberName
        self.isExpanded = isExpanded
        self.deleteTitle = deleteTitle
        self.archiveTitle = archiveTitle
        self.canDelete = canDelete
        self.canArchive = canArchive
        self.canEdit = canEdit
        self.onExpand = onExpand
        self.onScheduleEdit = onScheduleEdit
        self.onEdit = onEdit
        self.onDelete = onDelete
        self.onArchive = onArchive
        self.onComplete = onComplete
        self.intervalStatus = intervalStatus
        self.isSaving = isSaving
        self.isSelectionMode = isSelectionMode
        self.isSelected = isSelected
        self.reservesBottomBand = reservesBottomBand
        self.onToggleSelect = onToggleSelect
    }

    private var isCompleted: Bool { todo.status == .done }

    var body: some View {
        VStack(spacing: .zero) {
            todoRowContent
            if isExpanded {
                expansionPanel
                panelBottomProbe
                if reservesBottomBand { bottomBand }
            }
            Divider().padding(.leading, isExpanded ? DSSpacing.screenMarginMd : HomeViewLayout.expandedDividerInset)
        }
        .id(rowID)
    }

    private var todoRowContent: some View {
        HStack(spacing: DSSpacing.gapMd) {
            if isSelectionMode {
                selectionCircle
            }
            statusAndTitle
            if isSaving {
                savingIndicator
            } else {
                scheduleDate
            }
        }
        .padding(.leading, isSelectionMode ? HomeViewLayout.selectionCircleInset : 0)
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .background(Color.parentodoCardBg)
    }

    // Figma: 24pt circle whose centre sits 42pt from the row's leading edge.
    private var selectionCircle: some View {
        ZStack {
            Circle()
                .fill(isSelected ? Color.parentodoPink : Color.onboardingBorder)
            if isSelected {
                Image(systemName: "checkmark")
                    .parentodoFont(12, weight: .bold)
                    .foregroundStyle(.white)
            }
        }
        .frame(width: HomeViewLayout.selectionCircleSize, height: HomeViewLayout.selectionCircleSize)
        .accessibilityHidden(true)
    }

    private var statusAndTitle: some View {
        HStack(spacing: DSSpacing.gapMd) {
            Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                .parentodoFont(22)
                .foregroundColor(isCompleted ? .parentodoPinkDark : .gray.opacity(0.3))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: HomeViewLayout.compactTextSpacing) {
                Text(displayTitle ?? todo.title)
                    .font(.zenMaru(16, relativeTo: .body))
                    .foregroundColor(isCompleted ? Color.onboardingSecondaryText : Color.onboardingBodyText)
                    .strikethrough(isCompleted)
                    .lineLimit(1)
                if let name = memberName {
                    Text(name)
                        .font(.zenMaru(12, relativeTo: .callout))
                        .foregroundColor(Color.onboardingSecondaryText)
                }
                intervalBadge
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { rowTapped() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowAccessibilityLabel)
        .accessibilityValue(
            isSelectionMode
                ? AppStrings.home(
                    isSelected
                        ? "home.accessibility.row.selected"
                        : "home.accessibility.row.not_selected",
                    defaultValue: isSelected ? "Selected" : "Not selected"
                )
                : isCompleted
                    ? AppStrings.home("home.accessibility.row.completed", defaultValue: "Completed")
                    : AppStrings.home("home.accessibility.row.not_completed", defaultValue: "Not completed")
        )
        .accessibilityHint(
            isSelectionMode
                ? AppStrings.home("home.accessibility.row.select_hint", defaultValue: "Double tap to toggle selection.")
                : isExpanded
                    ? AppStrings.home(
                        "home.accessibility.row.collapse_hint",
                        defaultValue: "Expanded. Double tap to collapse."
                    )
                    : AppStrings.home("home.accessibility.row.expand_hint", defaultValue: "Double tap to expand.")
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("todo-row-\(todo.id)")
        .accessibilityAction { rowTapped() }
    }

    private func rowTapped() {
        if isSelectionMode {
            onToggleSelect?()
        } else {
            onExpand?()
        }
    }
}

private extension TodoItemRowFigma {
    var savingIndicator: some View {
        ProgressView()
            .controlSize(.small)
            .frame(minWidth: HomeViewLayout.todoDateMinimumSize, minHeight: HomeViewLayout.todoDateMinimumSize)
            .accessibilityLabel(AppStrings.common("todo.saving", defaultValue: "Saving…"))
    }

    var expansionPanel: some View {
        TodoExpansionPanelView(
            memo: todo.memo, deleteTitle: deleteTitle, canDelete: canDelete,
            archiveTitle: archiveTitle, canArchive: canArchive,
            canEdit: canEdit,
            onDelete: { onDelete?() }, onArchive: { onArchive?() }, onEdit: { onEdit?() },
            onComplete: { onComplete?() },
            intervalStatus: intervalStatus
        )
        .background(Color.onboardingSurface)
        .transition(.opacity)
    }

    var panelBottomProbe: some View {
        Color.clear
            .frame(height: 1)
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: HomeExpandedPanelBottomKey.self,
                        value: geometry.frame(in: .named(HomeViewLayout.scrollSpace)).maxY
                    )
                }
            )
    }

    /// Scroll target below the panel, mounted only when the list has to move. Landing its
    /// bottom edge on the viewport bottom keeps the action row clear of the tab bar.
    var bottomBand: some View {
        Color.clear
            .frame(height: DSSpacing.screenMarginMd)
            .id(HomeViewLayout.expandedPanelBottomAnchor(rowID))
    }

    var scheduleDate: some View {
        Text(
            WindowDisplayFormatter.format(
                windowStart: todo.windowStart,
                windowEnd: todo.windowEnd,
                precision: todo.precision
            )
        )
        .parentodoFont(13)
        .foregroundColor(.secondary)
        .frame(minWidth: HomeViewLayout.todoDateMinimumSize, minHeight: HomeViewLayout.todoDateMinimumSize)
        .contentShape(Rectangle())
        .onTapGesture { if isSelectionMode { onToggleSelect?() } else { onScheduleEdit?() } }
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("todo-date-\(todo.id)")
        .accessibilityHint(
            isSelectionMode
                ? AppStrings.home("home.accessibility.row.select_hint", defaultValue: "Double tap to toggle selection.")
                : AppStrings.home("home.accessibility.row.schedule_hint", defaultValue: "Opens the schedule editor")
        )
        .accessibilityAction {
            if isSelectionMode { onToggleSelect?() } else { onScheduleEdit?() }
        }
    }

    @ViewBuilder
    var intervalBadge: some View {
        switch intervalStatus {
        case .satisfied:
            EmptyView()
        case .violated, .unknown:
            Text(intervalBadgeText)
                .parentodoFont(11, weight: .semibold)
                .foregroundColor(intervalStatus == .violated ? .red : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((intervalStatus == .violated ? Color.red : Color.gray).opacity(0.12))
                .clipShape(Capsule())
                .accessibilityLabel(intervalBadgeAccessibilityLabel)
        }
    }

    var intervalBadgeText: String {
        switch intervalStatus {
        case .satisfied:
            return ""
        case .violated:
            return AppStrings.common("todo.interval.violated", defaultValue: "Interval conflict")
        case .unknown:
            return AppStrings.common("todo.interval.unknown", defaultValue: "Interval unknown")
        }
    }

    var intervalBadgeAccessibilityLabel: String {
        switch intervalStatus {
        case .satisfied:
            return ""
        case .violated:
            return AppStrings.common(
                "todo.interval.violated.accessibility",
                defaultValue: "Minimum interval is not satisfied"
            )
        case .unknown:
            return AppStrings.common(
                "todo.interval.unknown.accessibility",
                defaultValue: "Minimum interval cannot be determined"
            )
        }
    }

    var rowAccessibilityLabel: String {
        let title = displayTitle ?? todo.title
        guard intervalStatus != .satisfied else { return title }
        return "\(title), \(intervalBadgeAccessibilityLabel)"
    }
}
