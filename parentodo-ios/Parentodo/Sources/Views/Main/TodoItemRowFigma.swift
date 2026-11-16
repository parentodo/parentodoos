import SwiftUI

struct TodoItemRowFigma: View {
    let todo: Todo
    let displayTitle: String?
    let rowID: String
    let memberName: String?
    var avatarStyle: FamilyMember.FamilyAvatarStyle?
    let isExpanded: Bool
    let archiveTitle: String
    let canArchive: Bool
    let canEdit: Bool
    let onExpand: (() -> Void)?
    let onScheduleEdit: (() -> Void)?
    let onEdit: (() -> Void)?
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
            archiveTitle: AppStrings.home("home.lifecycle.archive", defaultValue: "Archive"),
            canArchive: true, onExpand: nil, onScheduleEdit: nil,
            onArchive: nil, onComplete: nil, intervalStatus: .unknown, isSaving: false,
            isSelectionMode: false, isSelected: false, onToggleSelect: nil
        )
    }

    init(
        todo: Todo, displayTitle: String?, rowID: String, memberName: String?,
        avatarStyle: FamilyMember.FamilyAvatarStyle? = nil, isExpanded: Bool,
        archiveTitle: String, canArchive: Bool,
        canEdit: Bool = false,
        onExpand: (() -> Void)?, onScheduleEdit: (() -> Void)?, onEdit: (() -> Void)? = nil,
        onArchive: (() -> Void)?, onComplete: (() -> Void)?, intervalStatus: IntervalStatus,
        isSaving: Bool = false, isSelectionMode: Bool = false, isSelected: Bool = false,
        reservesBottomBand: Bool = false, onToggleSelect: (() -> Void)? = nil
    ) {
        self.todo = todo
        self.displayTitle = displayTitle
        self.rowID = rowID
        self.memberName = memberName
        self.avatarStyle = avatarStyle
        self.isExpanded = isExpanded
        self.archiveTitle = archiveTitle
        self.canArchive = canArchive
        self.canEdit = canEdit
        self.onExpand = onExpand
        self.onScheduleEdit = onScheduleEdit
        self.onEdit = onEdit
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
            HomeRowDivider()
        }
        .id(rowID)
    }

    private var todoRowContent: some View {
        HStack(spacing: DSSpacing.space8) {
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
        .frame(minHeight: DSControlHeight.row)
    }

    // Figma: 24pt circle whose centre sits 42pt from the row's leading edge.
    private var selectionCircle: some View {
        ZStack {
            Circle()
                .fill(isSelected ? DSColor.fillPrimary : DSColor.strokeCheckOff)
            if isSelected {
                Image(systemName: "checkmark")
                    .symbolFont(12, weight: .bold)
                    .foregroundStyle(DSColor.strokePhoto)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: HomeViewLayout.selectionCircleSize, height: HomeViewLayout.selectionCircleSize)
        .accessibilityHidden(true)
    }

    private var statusAndTitle: some View {
        HStack(spacing: DSSpacing.space8) {
            DSAvatar(size: .row, badge: isCompleted ? .small : nil) {
                if let avatarStyle {
                    AvatarImageView(style: avatarStyle, size: DSComponentWidth.avatarRow - DSFeltWidth.avatar * 2)
                }
            }
            VStack(alignment: .leading, spacing: DSSpacing.space2) {
                Text(displayTitle ?? todo.title)
                    .dsText(.body, ink: isCompleted ? .secondary : .body)
                    .strikethrough(isCompleted)
                    .lineLimit(1)
                if let name = memberName {
                    Text(name).dsText(.caption, ink: .secondary)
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
            .frame(minWidth: DSHitArea.minimum, minHeight: DSHitArea.minimum)
            .accessibilityLabel(AppStrings.common("todo.saving", defaultValue: "Saving…"))
    }

    var expansionPanel: some View {
        TodoExpansionPanelView(
            memo: todo.memo,
            archiveTitle: archiveTitle, canArchive: canArchive,
            canEdit: canEdit,
            onArchive: { onArchive?() }, onEdit: { onEdit?() },
            onComplete: { onComplete?() },
            intervalStatus: intervalStatus
        )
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
            .frame(height: DSSpacing.space16)
            .id(HomeViewLayout.expandedPanelBottomAnchor(rowID))
    }

    var scheduleDate: some View {
        DSChip(
            .time(time: WindowDisplayFormatter.format(
                windowStart: todo.windowStart,
                windowEnd: todo.windowEnd,
                precision: todo.precision
            )),
            accessibilityIdentifier: "todo-date-\(todo.id)"
        ) {
            if isSelectionMode { onToggleSelect?() } else { onScheduleEdit?() }
        }
        .accessibilityHint(
            isSelectionMode
                ? AppStrings.home("home.accessibility.row.select_hint", defaultValue: "Double tap to toggle selection.")
                : AppStrings.home("home.accessibility.row.schedule_hint", defaultValue: "Opens the schedule editor")
        )
    }

    @ViewBuilder
    var intervalBadge: some View {
        switch intervalStatus {
        case .satisfied:
            EmptyView()
        case .violated:
            Text(intervalBadgeText)
                .dsText(.captionTag, ink: .accent)
                .padding(.vertical, DSSpacing.space4)
                .padding(.horizontal, DSSpacing.space6)
                .dsSurface(.tag)
                .accessibilityLabel(intervalBadgeAccessibilityLabel)
        case .unknown:
            DSTag(intervalBadgeText)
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
