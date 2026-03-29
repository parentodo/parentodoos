import SwiftUI

struct FilterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedItems: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            // Header (Figma: "全てのやること" with pink checkmark icon)
            HStack {
                Text("All Todos")
                    .font(.system(size: 18, weight: .bold))

                Spacer()

                Button { dismiss() } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.parentodoPinkDark)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            // Flat list (Figma: no section headers, just a continuous list)
            ScrollView {
                VStack(spacing: 0) {
                    // Family members
                    ForEach(HardcodedData.familyMembers) { member in
                        FilterRow(
                            icon: { AvatarImageView(style: member.avatarStyle, size: 36) },
                            title: member.name,
                            isSelected: selectedItems.contains(member.name),
                            action: { toggleSelection(member.name) }
                        )
                    }

                    // Todo sets
                    ForEach(HardcodedData.todoSets) { todoSet in
                        FilterRow(
                            icon: { TodoSetImageView(todoSet: todoSet, size: 32) },
                            title: todoSet.title,
                            isSelected: selectedItems.contains(todoSet.title),
                            action: { toggleSelection(todoSet.title) }
                        )
                    }

                    // その他
                    FilterRow(
                        icon: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 24))
                                .foregroundColor(.secondary)
                        },
                        title: "Other",
                        isSelected: selectedItems.contains("Other"),
                        action: { toggleSelection("Other") }
                    )
                }
                .padding(.horizontal, 20)
            }
        }
        .background(Color.parentodoBg)
    }

    private func toggleSelection(_ item: String) {
        if selectedItems.contains(item) {
            selectedItems.remove(item)
        } else {
            selectedItems.insert(item)
        }
    }
}

// MARK: - Filter Row (flat Figma style)

private struct FilterRow<Icon: View>: View {
    @ViewBuilder let icon: () -> Icon
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                icon()
                    .frame(width: 36, height: 36)

                Text(title)
                    .font(.system(size: 16))
                    .foregroundColor(.primary)

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundColor(.parentodoPinkDark)
                }
            }
            .padding(.vertical, 12)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
