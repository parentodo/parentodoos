import SwiftUI

struct SettingView: View {
    @State private var showAddMember = false
    @State private var enabledCategories: Set<TimeCategory> = Set(TimeCategory.allCases)
    @State private var showBackupAlert = false

    var body: some View {
        NavigationStack {
            List {
                // Family members section - with pink "+" in header
                Section {
                    ForEach(HardcodedData.familyMembers) { member in
                        HStack(spacing: 12) {
                            FeltDollAvatar(style: member.avatarStyle, size: 40)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.name)
                                    .font(.system(size: 16, weight: .medium))
                                Text(member.role.rawValue)
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            // Figma: "編集" button instead of chevron
                            Button("編集") {}
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.parentodoPinkDark)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    HStack {
                        Text("家族")
                        Spacer()
                        // Figma: pink circle "+" button at top-right
                        Button {
                            showAddMember = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }
                }

                // Time category toggles - INLINE (Figma: pink Toggle switches)
                Section("時間カテゴリの表示") {
                    ForEach(TimeCategory.allCases) { category in
                        Toggle(category.displayName, isOn: Binding(
                            get: { enabledCategories.contains(category) },
                            set: { isOn in
                                if isOn {
                                    enabledCategories.insert(category)
                                } else {
                                    enabledCategories.remove(category)
                                }
                            }
                        ))
                        .tint(.parentodoPinkDark)
                    }
                }

                // Sort settings (keep as NavigationLink)
                Section {
                    NavigationLink("ソート順") {
                        SortSettingsView()
                    }
                }

                // Todo sets - renamed section with "詳細" links
                Section("利用中のやることセット") {
                    ForEach(HardcodedData.todoSets) { todoSet in
                        HStack(spacing: 12) {
                            Image(systemName: todoSet.icon)
                                .foregroundColor(.parentodoPinkDark)
                                .frame(width: 32)

                            Text(todoSet.title)
                                .font(.system(size: 16))

                            Spacer()

                            // Figma: "詳細" link instead of item count
                            Text("詳細")
                                .font(.system(size: 14))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }
                }

                // Premium plan banner
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.yellow)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("有料プラン（広告非表示）")
                                .font(.system(size: 16, weight: .medium))
                            Text("すべての機能をフルに活用")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 14))
                            .foregroundColor(.gray)
                    }
                    .padding(.vertical, 4)
                }

                // Backup button
                Section {
                    Button {
                        showBackupAlert = true
                    } label: {
                        HStack {
                            Image(systemName: "arrow.clockwise.icloud")
                                .foregroundColor(.parentodoPinkDark)
                            Text("バックアップ")
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14))
                                .foregroundColor(.gray)
                        }
                    }
                }
            }
            .navigationTitle("設定")
            .alert("メンバー追加", isPresented: $showAddMember) {
                Button("OK") {}
            } message: {
                Text("デモ版では追加できません")
            }
            .alert("バックアップ", isPresented: $showBackupAlert) {
                Button("OK") {}
            } message: {
                Text("デモ版ではバックアップできません")
            }
        }
    }
}

// MARK: - Sort Settings

struct SortSettingsView: View {
    @State private var selectedSort = 0
    private let sortOptions = ["時間カテゴリ順", "担当者順", "ラベル順", "作成日順"]

    var body: some View {
        List {
            ForEach(sortOptions.indices, id: \.self) { index in
                HStack {
                    Text(sortOptions[index])
                    Spacer()
                    if index == selectedSort {
                        Image(systemName: "checkmark")
                            .foregroundColor(.parentodoPinkDark)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selectedSort = index }
            }
        }
        .navigationTitle("ソート順")
    }
}
