import SwiftUI

struct SettingView: View {
    @State private var showAddMember = false
    @State private var enabledCategories: Set<TimeCategory> = Set(TimeCategory.allCases)
    @State private var showBackupAlert = false

    var body: some View {
        NavigationStack {
            List {
                // Family members (Figma: children first, "編集" buttons, "+" in header, no role subtitle)
                Section {
                    ForEach(HardcodedData.familyMembers) { member in
                        HStack(spacing: 12) {
                            AvatarImageView(style: member.avatarStyle, size: 40)

                            Text(member.name)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.parentodoText)

                            Spacer()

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
                        Button {
                            showAddMember = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }
                }

                // Active todo sets only (Figma shows 3: 出産準備, 出産後のうつ管理, 予防接種)
                Section("利用中のやることセット") {
                    ForEach(HardcodedData.activeTodoSets) { todoSet in
                        HStack(spacing: 12) {
                            TodoSetImageView(todoSet: todoSet, size: 32)

                            Text(todoSet.title)
                                .font(.system(size: 16))
                                .foregroundColor(.parentodoText)

                            Spacer()

                            Text("詳細")
                                .font(.system(size: 14))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }
                }

                // Period display toggles (Figma: 9 categories inline)
                Section("期間表示") {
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

                // Premium plan banner
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.yellow)

                        Text("有料プラン（広告非表示）")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.parentodoText)

                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                // Backup button
                Section {
                    Button {
                        showBackupAlert = true
                    } label: {
                        HStack {
                            Text("バックアップ")
                                .foregroundColor(.parentodoText)
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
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
    @State private var selectedSort = "時間カテゴリ順"
    private let sortOptions = ["時間カテゴリ順", "担当者順", "ラベル順", "作成日順"]

    var body: some View {
        List {
            ForEach(sortOptions, id: \.self) { option in
                HStack {
                    Text(option)
                    Spacer()
                    if option == selectedSort {
                        Image(systemName: "checkmark")
                            .foregroundColor(.parentodoPinkDark)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selectedSort = option }
            }
        }
        .navigationTitle("ソート順")
    }
}
