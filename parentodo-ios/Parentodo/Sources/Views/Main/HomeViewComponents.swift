import SwiftUI

enum HomeViewLayout {
    static let compactTextSpacing: CGFloat = 2
    static let adHeight: CGFloat = 62
    /// Bottom band the iOS 26 floating tab bar occupies, reserved once at the list end.
    static let bottomBarClearance: CGFloat = 80
    static let scrollSpace = "homeTodoScroll"
    static let sectionVerticalInset: CGFloat = 10
    static let todoDateMinimumSize: CGFloat = 44
    static let expandedDividerInset: CGFloat = 64
    static let selectionCircleSize: CGFloat = 24
    static let selectionCircleInset: CGFloat = 14
    static let selectionShift: CGFloat = 32
    static let selectionActionButtonWidth: CGFloat = 154

    static func expandedPanelBottomAnchor(_ rowID: String) -> String { "\(rowID):panelBottom" }
}

/// Bottom edge of the expanded panel in the scroll viewport, so HomeView can scroll only
/// when the panel does not fit below its row.
struct HomeExpandedPanelBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Geometry carrier for the expanded panel. A plain class keeps the per-scroll-frame
/// updates from invalidating HomeView.
final class HomeScrollMetrics {
    var expandedPanelBottom: CGFloat = .greatestFiniteMagnitude
    var viewportHeight: CGFloat = .greatestFiniteMagnitude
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
    var reservesBottomBand: Bool = false
    var onToggleSelect: (() -> Void)?
    var onEdit: () -> Void = {}

    var body: some View {
        TodoItemRowFigma(
            todo: todo,
            displayTitle: displayTitle,
            rowID: rowID,
            memberName: memberName,
            isExpanded: isExpanded,
            archiveTitle: lifecycleViewModel.secondaryLifecycleButtonTitle(for: todo),
            canArchive: lifecycleViewModel.canPerformSecondaryLifecycleAction(todo, store: store),
            canEdit: todo.guideId == nil,
            onExpand: onExpand,
            onScheduleEdit: onScheduleEdit,
            onEdit: onEdit,
            onArchive: {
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
            reservesBottomBand: reservesBottomBand,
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
            RoundedRectangle(cornerRadius: DSRadius.thumbL)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.85, green: 0.88, blue: 0.92), Color(red: 0.9, green: 0.92, blue: 0.95)],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .frame(height: HomeViewLayout.adHeight)
            HStack {
                VStack(alignment: .leading, spacing: HomeViewLayout.compactTextSpacing) {
                    Text(AppStrings.home("home.ad.label", defaultValue: "AD"))
                        .font(.zenMaru(DSFont.captionTag, relativeTo: .caption))
                        .foregroundColor(.secondary)
                    Text(AppStrings.home("home.ad.copy", defaultValue: "Supporting your safe family trips."))
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                        .foregroundColor(.primary.opacity(0.8))
                }
                .padding(.leading, DSSpacing.space16)
                Spacer()
                Image(systemName: "car.fill")
                    .symbolFont(28)
                    .foregroundColor(.secondary.opacity(0.5))
                    .padding(.trailing, DSSpacing.space16)
                    .accessibilityHidden(true)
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
            HStack(spacing: DSSpacing.space8) {
                Text(AppStrings.home("home.rescheduled.title", defaultValue: "Rescheduled"))
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .foregroundColor(.primary)
                Text("\(count)")
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundColor(.primary.opacity(0.6))
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .symbolFont(12, weight: .medium)
                    .foregroundColor(.primary.opacity(0.4))
                    .accessibilityHidden(true)
                Spacer()
            }
            .padding(.horizontal, DSSpacing.space16)
            .padding(.vertical, DSSpacing.space12)
            .background(DSColor.surfacePage)
        }
        .accessibilityValue(
            isExpanded
                ? AppStrings.home("home.accessibility.section.expanded", defaultValue: "Expanded")
                : AppStrings.home("home.accessibility.section.collapsed", defaultValue: "Collapsed")
        )
        .accessibilityIdentifier("home-reschedule-header")
        Divider().padding(.leading, DSSpacing.space16)
    }
}

struct TimeSectionHeader: View {
    let category: TimeCategory
    let onAdd: () -> Void
    var isAddDisabled: Bool = false

    var body: some View {
        HStack {
            Text(category.displayName)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .foregroundColor(DSColor.inkBody)
            if let dateLabel = category.dateLabel {
                Text(dateLabel)
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundColor(DSColor.inkSecondary)
            }
            Spacer()
            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .symbolFont(22)
                    .foregroundColor(isAddDisabled ? DSColor.fillPrimaryDisabled : DSColor.fillPrimary)
                    .accessibilityHidden(true)
            }
            .disabled(isAddDisabled)
            .accessibilityLabel(AppStrings.home("home.accessibility.add_todo", defaultValue: "Add todo"))
            .accessibilityIdentifier("home-add-todo-button")
        }
        .padding(.horizontal, DSSpacing.space16)
        .padding(.vertical, HomeViewLayout.sectionVerticalInset)
        .background(DSColor.surfacePage)
        Divider().padding(.leading, DSSpacing.space16)
    }
}

// MARK: - Home selection mode

struct HomeSelectionHeader: View {
    let selectedCount: Int
    let onSelectAll: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            Text(AppStrings.format("Home", "home.selection.selected_count", defaultValue: "%d selected", selectedCount))
            .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
            .foregroundStyle(DSColor.inkHeading)
            Spacer()
            selectionHeaderPill(
                title: AppStrings.home("home.selection.select_all", defaultValue: "Select all"),
                identifier: "home-selection-select-all",
                action: onSelectAll
            )
            selectionHeaderPill(
                title: AppStrings.home("home.selection.cancel", defaultValue: "Cancel"),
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
                .font(.zenMaru(DSFont.caption, relativeTo: .caption))
                .foregroundColor(DSColor.inkBody)
                .padding(.horizontal, DSSpacing.space12)
                .frame(height: DSControlHeight.chip)
                .background(Capsule().fill(DSColor.fillMuted))
                .contentShape(Capsule())
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

struct HomeSelectionActionBar: View {
    let isDisabled: Bool
    let onComplete: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            selectionActionButton(
                title: AppStrings.home("home.lifecycle.complete", defaultValue: "Complete"),
                identifier: "home-selection-complete",
                action: onComplete
            )
            selectionActionButton(
                title: AppStrings.home("home.lifecycle.archive", defaultValue: "Archive"),
                identifier: "home-selection-archive",
                action: onArchive
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.space16)
        .padding(.bottom, DSSpacing.space24)
    }

    private func selectionActionButton(
        title: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.zenMaru(DSFont.body, relativeTo: .headline))
                .foregroundStyle(
                    isDisabled
                        ? DSColor.inkSecondary
                        : DSColor.inkOnPrimary
                )
                .frame(width: HomeViewLayout.selectionActionButtonWidth, height: DSControlHeight.field)
                .background(isDisabled ? DSColor.fillPrimaryDisabled : DSColor.fillPrimary)
                .clipShape(Capsule())
        }
        .disabled(isDisabled)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}
