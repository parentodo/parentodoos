import SwiftUI

struct FilterView: View {
    @Environment(FamilyDataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMemberIds: Set<String> = []
    @State private var selectedGuideIds: Set<String> = []
    @State private var includesUnguided = false

    var body: some View {
        VStack(spacing: 0) {
            // Header (Figma: "全てのやること" with pink checkmark icon)
            HStack {
                Text(AppStrings.home("filter.title", defaultValue: "All Todos"))
                    .font(.zenMaru(DSFont.body, relativeTo: .headline))
                    .foregroundColor(DSColor.inkHeading)

                Spacer()

                Button {
                    store.setHomeFilters(
                        memberIds: selectedMemberIds,
                        guideIds: selectedGuideIds,
                        includesUnguided: includesUnguided
                    )
                    dismiss()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolFont(24)
                        .foregroundColor(DSColor.fillPrimary)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel(AppStrings.home("filter.apply", defaultValue: "Apply filters"))
                .accessibilityIdentifier("filter-apply")
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.vertical, DSSpacing.space16)

            // Flat list (Figma: no section headers, just a continuous list)
            ScrollView {
                VStack(spacing: 0) {
                    // Family members
                    ForEach(store.members) { member in
                        FilterRow(
                            icon: { AvatarImageView(style: member.avatarStyle, size: 36) },
                            title: member.name,
                            isSelected: selectedMemberIds.contains(member.id),
                            identifier: "filter-member-\(member.id)",
                            action: { toggleSelection(member.id, in: &selectedMemberIds) }
                        )
                    }

                    // Guides
                    ForEach(store.availableGuides) { guide in
                        FilterRow(
                            icon: {
                                Text(guide.icon)
                                    .symbolFont(20)
                                    .frame(width: 32, height: 32)
                            },
                            title: guide.displayTitle,
                            isSelected: selectedGuideIds.contains(guide.id),
                            identifier: "filter-guide-\(guide.id)",
                            action: { toggleSelection(guide.id, in: &selectedGuideIds) }
                        )
                    }

                    // その他
                    FilterRow(
                        icon: {
                            Image(systemName: "ellipsis.circle.fill")
                                .symbolFont(20)
                                .foregroundColor(.gray)
                                .frame(width: 32, height: 32)
                                .accessibilityHidden(true)
                        },
                        title: AppStrings.home("filter.others", defaultValue: "Others"),
                        isSelected: includesUnguided,
                        identifier: "filter-others",
                        action: { includesUnguided.toggle() }
                    )
                }
            }
        }
        .background(DSColor.surfacePage)
        .onAppear {
            selectedMemberIds = store.selectedFilterMemberIds
            selectedGuideIds = store.selectedFilterGuideIds
            includesUnguided = store.includesUnguidedFilter
        }
    }

    private func toggleSelection(_ item: String, in selection: inout Set<String>) {
        if selection.contains(item) {
            selection.remove(item)
        } else {
            selection.insert(item)
        }
    }
}

// MARK: - Filter Row (Figma: avatar/icon + text + pink checkmark)

struct FilterRow<Icon: View>: View {
    @ViewBuilder let icon: () -> Icon
    let title: String
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.space12) {
                icon()

                Text(title)
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .foregroundColor(.primary)

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .symbolFont(22)
                    .foregroundColor(isSelected ? DSColor.iconPrimary : .gray.opacity(0.3))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DSSpacing.space20)
            .padding(.vertical, DSSpacing.space12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected ? AppStrings.common("app.action.selected", defaultValue: "Selected") : "")
        .accessibilityIdentifier(identifier)
    }
}
