import SwiftUI

struct SettingView: View {
    @State private var showAddMember = false

    var body: some View {
        NavigationStack {
            List {
                // Family members section - with felt doll avatars
                Section("家族") {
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

                            Image(systemName: "chevron.right")
                                .font(.system(size: 14))
                                .foregroundColor(.gray)
                        }
                        .padding(.vertical, 4)
                    }

                    Button {
                        showAddMember = true
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle.fill")
                                .foregroundColor(.parentodoPinkDark)
                            Text("メンバーを追加")
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }
                }

                // View settings
                Section("表示設定") {
                    NavigationLink("時間カテゴリの表示") {
                        TimeCategorySettingsView()
                    }
                    NavigationLink("ソート順") {
                        SortSettingsView()
                    }
                }

                // Plans
                Section("プラン管理") {
                    ForEach(HardcodedData.todoSets) { todoSet in
                        HStack(spacing: 12) {
                            Image(systemName: todoSet.icon)
                                .foregroundColor(.parentodoPinkDark)
                                .frame(width: 32)

                            Text(todoSet.title)
                                .font(.system(size: 16))

                            Spacer()

                            Text("\(todoSet.items.count)項目")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                    }
                }

                // App info
                Section("アプリ情報") {
                    HStack {
                        Text("バージョン")
                        Spacer()
                        Text("1.0.0")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("設定")
            .alert("メンバー追加", isPresented: $showAddMember) {
                Button("OK") {}
            } message: {
                Text("デモ版では追加できません")
            }
        }
    }
}

// MARK: - Time Category Settings

struct TimeCategorySettingsView: View {
    @State private var enabledCategories: Set<TimeCategory> = Set(TimeCategory.allCases)

    var body: some View {
        List {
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
        .navigationTitle("時間カテゴリ")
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
