import SwiftUI

enum HomeViewLayout {
    static let compactTextSpacing: CGFloat = 2
    static let adHeight: CGFloat = 62
    static let selectionCircleSize: CGFloat = 24
    static let selectionActionButtonWidth: CGFloat = 154
    /// Bottom band the iOS 26 floating tab bar occupies, reserved once at the list end.
    static let bottomBarClearance: CGFloat = 80
    static let scrollSpace = "homeTodoScroll"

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
            avatarStyle: todo.subjectMemberId.flatMap { store.membersById[$0]?.avatarStyle },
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
        HStack {
            VStack(alignment: .leading, spacing: DSSpacing.space2) {
                Text(AppStrings.home("home.ad.label", defaultValue: "AD"))
                    .dsText(.caption, ink: .secondary)
                Text(AppStrings.home("home.ad.copy", defaultValue: "Supporting your safe family trips."))
                    .dsText(.bodySmall, ink: .secondary)
            }
            .padding(.leading, DSSpacing.space16)
            Spacer()
            Image(systemName: "car.fill")
                .symbolFont(DSGlyphSize.headerIcon)
                .foregroundStyle(DSColor.inkSecondary)
                .padding(.trailing, DSSpacing.space16)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .frame(height: HomeViewLayout.adHeight)
        .background(DSColor.fillMuted, in: RoundedRectangle(cornerRadius: DSRadius.card))
    }
}

/// Spec §6.5 main section card, 341 wide and centred on the 12pt page margin, 20 above the next.
struct HomeSectionCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        DSCard(.section) { content }
            .frame(maxWidth: DSComponentWidth.sectionCard)
            .padding(.horizontal, DSSpacing.space12)
            .padding(.bottom, DSSpacing.space20)
    }
}

struct HomeRowDivider: View {
    var body: some View {
        Color.clear
            .frame(height: DSLineWidth.divider)
            .dsSurface(.divider)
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
                    .dsText(.bodySmall)
                Text("\(count)")
                    .dsText(.body, ink: .secondary)
                Spacer()
                DSDisclosureGlyph(isExpanded: isExpanded)
            }
            .frame(minHeight: DSControlHeight.sectionHeaderCard)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityValue(
            isExpanded
                ? AppStrings.home("home.accessibility.section.expanded", defaultValue: "Expanded")
                : AppStrings.home("home.accessibility.section.collapsed", defaultValue: "Collapsed")
        )
        .accessibilityIdentifier("home-reschedule-header")
    }
}

struct TimeSectionHeader: View {
    let category: TimeCategory
    let onAdd: () -> Void
    var isAddDisabled: Bool = false

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            Text(category.displayName)
                .dsText(.bodySmall)
                .accessibilityAddTraits(.isHeader)
            if let dateLabel = category.dateLabel {
                Text(dateLabel).dsText(.bodySmall, ink: .secondary)
            }
            Spacer(minLength: DSSpacing.space8)
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .symbolFont(DSGlyphSize.addCross, weight: .heavy)
                    .foregroundStyle(DSColor.strokePhoto)
                    .frame(width: DSControlHeight.addIcon, height: DSControlHeight.addIcon)
                    .dsSurface(.capsule(
                        fill: isAddDisabled ? DSColor.fillPrimaryDisabled : DSColor.iconPrimary,
                        feltWidth: DSFeltWidth.toggle
                    ))
                    .dsMinimumHitArea()
                    .accessibilityHidden(true)
            }
            .buttonStyle(DSFlatButtonStyle())
            .disabled(isAddDisabled)
            .accessibilityLabel(AppStrings.home("home.accessibility.add_todo", defaultValue: "Add todo"))
            .accessibilityIdentifier("home-add-todo-button")
        }
        .frame(minHeight: DSControlHeight.sectionHeaderCard)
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
