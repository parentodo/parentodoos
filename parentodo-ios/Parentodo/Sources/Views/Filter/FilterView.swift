import SwiftUI

struct FilterView: View {
    @Environment(FamilyDataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMemberIds: Set<String> = []
    @State private var selectedGuideIds: Set<String> = []
    @State private var includesUnguided = false

    private static let avatarPictureSize = DSComponentWidth.avatarRow - DSFeltWidth.avatar * 2

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(AppStrings.home("filter.title", defaultValue: "All Todos"))
                    .dsText(.body, ink: .body)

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
                        .symbolFont(DSGlyphSize.headerIcon)
                        .foregroundColor(DSColor.iconPrimary)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel(AppStrings.home("filter.apply", defaultValue: "Apply filters"))
                .accessibilityIdentifier("filter-apply")
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.vertical, DSSpacing.space16)

            ScrollView {
                VStack(spacing: 0) {
                    // Family members
                    ForEach(store.members) { member in
                        FilterRow(
                            icon: {
                                DSAvatar(size: .row) {
                                    AvatarImageView(style: member.avatarStyle, size: Self.avatarPictureSize)
                                }
                            },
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
                                DSThumbnail(size: .guide) {
                                    GuideGlyphIcon(guideId: guide.id, size: DSGlyphSize.disclosure)
                                }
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
                            DSThumbnail(size: .guide) {
                                Image(systemName: "ellipsis.circle.fill")
                                    .symbolFont(DSGlyphSize.disclosure)
                                    .foregroundColor(DSColor.inkSecondary)
                                    .accessibilityHidden(true)
                            }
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
        .presentationCornerRadius(DSBottomSheet<EmptyView>.topRadius)
        .presentationBackground(DSColor.surfacePage)
        .presentationDragIndicator(.hidden)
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

// MARK: - Filter Row

struct FilterRow<Icon: View>: View {
    @ViewBuilder let icon: () -> Icon
    let title: String
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DSListRow(title, style: .filter, leading: icon) {
                DSCheckGlyph(isOn: isSelected, isEnabled: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected ? AppStrings.common("app.action.selected", defaultValue: "Selected") : "")
        .accessibilityIdentifier(identifier)
    }
}
