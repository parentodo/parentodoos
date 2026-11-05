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
    let onExpand: (() -> Void)?
    let onScheduleEdit: (() -> Void)?
    let onDelete: (() -> Void)?
    let onArchive: (() -> Void)?
    let onComplete: (() -> Void)?
    let intervalStatus: IntervalStatus
    let isSaving: Bool

    init(todo: Todo, rowID: String, memberName: String?) {
        self.init(
            todo: todo, displayTitle: nil, rowID: rowID, memberName: memberName, isExpanded: false,
            deleteTitle: AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete"),
            archiveTitle: AppStrings.localized("home.lifecycle.archive", defaultValue: "Archive"),
            canDelete: true, canArchive: true, onExpand: nil, onScheduleEdit: nil,
            onDelete: nil, onArchive: nil, onComplete: nil, intervalStatus: .unknown, isSaving: false
        )
    }

    init(
        todo: Todo, displayTitle: String?, rowID: String, memberName: String?, isExpanded: Bool,
        deleteTitle: String, archiveTitle: String, canDelete: Bool, canArchive: Bool,
        onExpand: (() -> Void)?, onScheduleEdit: (() -> Void)?, onDelete: (() -> Void)?,
        onArchive: (() -> Void)?, onComplete: (() -> Void)?, intervalStatus: IntervalStatus,
        isSaving: Bool = false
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
        self.onExpand = onExpand
        self.onScheduleEdit = onScheduleEdit
        self.onDelete = onDelete
        self.onArchive = onArchive
        self.onComplete = onComplete
        self.intervalStatus = intervalStatus
        self.isSaving = isSaving
    }

    private var isCompleted: Bool { todo.status == .done }

    var body: some View {
        VStack(spacing: .zero) {
            todoRowContent
            if isExpanded { expansionPanel }
            Divider().padding(.leading, isExpanded ? DSSpacing.screenMarginMd : HomeViewLayout.expandedDividerInset)
        }
        .id(rowID)
        .accessibilityIdentifier("todo-row-\(todo.id)")
    }

    private var todoRowContent: some View {
        HStack(spacing: DSSpacing.gapMd) {
            statusAndTitle
            if isSaving {
                savingIndicator
            } else {
                scheduleDate
            }
        }
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .background(Color.parentodoCardBg)
    }

    private var savingIndicator: some View {
        ProgressView()
            .controlSize(.small)
            .frame(minWidth: HomeViewLayout.todoDateMinimumSize, minHeight: HomeViewLayout.todoDateMinimumSize)
            .accessibilityLabel(AppStrings.localized("todo.saving", defaultValue: "Saving…"))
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
        .onTapGesture { onExpand?() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(
            isCompleted
                ? AppStrings.localized("home.accessibility.row.completed", defaultValue: "Completed")
                : AppStrings.localized("home.accessibility.row.not_completed", defaultValue: "Not completed")
        )
        .accessibilityHint(
            isExpanded
                ? AppStrings.localized(
                    "home.accessibility.row.collapse_hint",
                    defaultValue: "Expanded. Double tap to collapse."
                )
                : AppStrings.localized(
                    "home.accessibility.row.expand_hint",
                    defaultValue: "Double tap to expand."
                )
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onExpand?() }
    }

    @ViewBuilder
    private var intervalBadge: some View {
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

    private var intervalBadgeText: String {
        switch intervalStatus {
        case .satisfied:
            return ""
        case .violated:
            return AppStrings.localized("todo.interval.violated", defaultValue: "Interval conflict")
        case .unknown:
            return AppStrings.localized("todo.interval.unknown", defaultValue: "Interval unknown")
        }
    }

    private var intervalBadgeAccessibilityLabel: String {
        switch intervalStatus {
        case .satisfied:
            return ""
        case .violated:
            return AppStrings.localized(
                "todo.interval.violated.accessibility",
                defaultValue: "Minimum interval is not satisfied"
            )
        case .unknown:
            return AppStrings.localized(
                "todo.interval.unknown.accessibility",
                defaultValue: "Minimum interval cannot be determined"
            )
        }
    }

    private var accessibilityLabel: String {
        let title = displayTitle ?? todo.title
        guard intervalStatus != .satisfied else { return title }
        return "\(title), \(intervalBadgeAccessibilityLabel)"
    }

    private var scheduleDate: some View {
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
        .onTapGesture { onScheduleEdit?() }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(
            AppStrings.localized("home.accessibility.row.schedule_hint", defaultValue: "Opens the schedule editor")
        )
        .accessibilityAction { onScheduleEdit?() }
    }

    private var expansionPanel: some View {
        TodoExpansionPanelView(
            memo: todo.memo, deleteTitle: deleteTitle, canDelete: canDelete,
            archiveTitle: archiveTitle, canArchive: canArchive,
            onDelete: { onDelete?() }, onArchive: { onArchive?() }, onComplete: { onComplete?() },
            intervalStatus: intervalStatus
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
