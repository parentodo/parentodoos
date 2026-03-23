import SwiftUI

struct FilterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMembers: Set<String> = []
    @State private var selectedCategories: Set<TimeCategory> = Set(TimeCategory.allCases)

    var body: some View {
        NavigationStack {
            List {
                // Family member filter - with felt doll avatars
                Section("メンバー") {
                    ForEach(HardcodedData.familyMembers.filter { $0.role != .child }) { member in
                        HStack(spacing: 12) {
                            FeltDollAvatar(style: member.avatarStyle, size: 32)

                            Text(member.name)

                            Spacer()

                            if selectedMembers.contains(member.name) {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.parentodoPinkDark)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectedMembers.contains(member.name) {
                                selectedMembers.remove(member.name)
                            } else {
                                selectedMembers.insert(member.name)
                            }
                        }
                    }
                }

                // Time category filter
                Section("時間カテゴリ") {
                    ForEach(TimeCategory.allCases) { category in
                        HStack {
                            Text(category.displayName)
                            Spacer()
                            if selectedCategories.contains(category) {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.parentodoPinkDark)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectedCategories.contains(category) {
                                selectedCategories.remove(category)
                            } else {
                                selectedCategories.insert(category)
                            }
                        }
                    }
                }
            }
            .navigationTitle("フィルター")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("リセット") {
                        selectedMembers = []
                        selectedCategories = Set(TimeCategory.allCases)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("適用") { dismiss() }
                        .fontWeight(.bold)
                        .foregroundColor(.parentodoPinkDark)
                }
            }
        }
    }
}
