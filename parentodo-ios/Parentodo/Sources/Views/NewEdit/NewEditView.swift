import SwiftUI

struct NewEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var selectedCategory: TimeCategory = .today
    @State private var selectedLabel = ""
    @State private var selectedAssignee = ""
    @State private var repeatOption = "なし"
    @State private var reminder = "なし"

    private let labels = ["離乳食", "予防接種", "健診", "買い物", ""]
    private let repeatOptions = ["なし", "毎日", "毎週", "毎月"]
    private let reminderOptions = ["なし", "5分前", "15分前", "30分前", "1時間前"]

    var body: some View {
        NavigationStack {
            List {
                // Title
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "pencil.line")
                            .foregroundColor(.parentodoPinkDark)
                        TextField("タイトル", text: $title)
                    }
                }

                // Time category
                Section("日時") {
                    Picker("カテゴリ", selection: $selectedCategory) {
                        ForEach(TimeCategory.allCases) { cat in
                            Text(cat.displayName).tag(cat)
                        }
                    }
                }

                // Label
                Section("ラベル") {
                    Picker("ラベル", selection: $selectedLabel) {
                        Text("なし").tag("")
                        ForEach(labels, id: \.self) { label in
                            if !label.isEmpty {
                                Text(label).tag(label)
                            }
                        }
                    }
                }

                // Assignee - with felt doll avatars
                Section("担当者") {
                    ForEach(HardcodedData.familyMembers.filter { $0.role != .child }) { member in
                        HStack(spacing: 12) {
                            FeltDollAvatar(style: member.avatarStyle, size: 32)
                            Text(member.name)
                            Spacer()
                            if selectedAssignee == member.name {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.parentodoPinkDark)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedAssignee = member.name
                        }
                    }
                }

                // Options
                Section("オプション") {
                    Picker("繰り返し", selection: $repeatOption) {
                        ForEach(repeatOptions, id: \.self) { Text($0) }
                    }
                    Picker("リマインダー", selection: $reminder) {
                        ForEach(reminderOptions, id: \.self) { Text($0) }
                    }
                }
            }
            .navigationTitle("新しいTodo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") { dismiss() }
                        .fontWeight(.bold)
                        .foregroundColor(.parentodoPinkDark)
                }
            }
        }
    }
}
