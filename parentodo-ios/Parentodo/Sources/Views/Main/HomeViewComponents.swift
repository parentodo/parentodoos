import SwiftUI

enum HomeViewLayout {
    static let compactTextSpacing: CGFloat = 2
    static let adHeight: CGFloat = 80
    static let listBottomInset: CGFloat = 80
    static let sectionVerticalInset: CGFloat = 10
    static let todoDateMinimumSize: CGFloat = 44
    static let expandedDividerInset: CGFloat = 64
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
                lifecycleViewModel.performSecondaryLifecycleAction(todo, store: store)
            },
            onComplete: {
                onCollapse()
                Task { @MainActor [onComplete, todo] in
                    try? await Task.sleep(for: .milliseconds(500))
                    onComplete(todo)
                }
            },
            intervalStatus: store.intervalStatus(for: todo)
        )
        .disabled(!store.mutationReadiness(for: todo.id).isReady)
        .overlay(alignment: .trailing) {
            if store.mutationReadiness(for: todo.id).isSaving {
                ProgressView(AppStrings.localized("todo.saving", defaultValue: "Saving…"))
                    .padding(.trailing, DSSpacing.screenMarginMd)
            }
        }
    }
}

struct AdBannerView: View {
    var body: some View {
        if let bannerImage = ImageAsset.adBanner.image {
            bannerImage
                .resizable()
                .scaledToFill()
                .frame(height: HomeViewLayout.adHeight)
                .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlMd))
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
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                    Text(AppStrings.localized("home.ad.copy", defaultValue: "Supporting your safe family trips."))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.primary.opacity(0.8))
                }
                .padding(.leading, DSSpacing.screenMarginMd)
                Spacer()
                Image(systemName: "car.fill")
                    .font(.system(size: 28))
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
            .padding(.horizontal, DSSpacing.screenMarginMd)
            .padding(.vertical, DSSpacing.componentPaddingYMd)
            .background(Color.white)
        }
        .accessibilityIdentifier("home-reschedule-header")
        Divider().padding(.leading, DSSpacing.screenMarginMd)
    }
}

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
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.vertical, HomeViewLayout.sectionVerticalInset)
        .background(Color.white)
        Divider().padding(.leading, DSSpacing.screenMarginMd)
    }
}
