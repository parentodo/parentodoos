import SwiftUI

struct StatusView: View {
    @State private var selectedPeriod: StatusPeriod = .thisMonth

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Period filter tabs (Figma: 全期間 / 今年 / 今月 / 今週)
                    HStack(spacing: 0) {
                        ForEach(StatusPeriod.allCases) { period in
                            Button {
                                selectedPeriod = period
                            } label: {
                                Text(period.rawValue)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(selectedPeriod == period ? .white : .secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule()
                                            .fill(selectedPeriod == period ? Color.parentodoPinkDark : Color.clear)
                                    )
                            }
                        }
                    }
                    .padding(.top, 8)

                    // Progress ring
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .stroke(Color.gray.opacity(0.15), lineWidth: 12)
                                .frame(width: 160, height: 160)

                            Circle()
                                .trim(from: 0, to: Double(HardcodedData.completionPercentage) / 100.0)
                                .stroke(Color.parentodoPinkDark, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                                .frame(width: 160, height: 160)
                                .rotationEffect(.degrees(-90))

                            VStack(spacing: 4) {
                                Text("\(HardcodedData.completionPercentage)%")
                                    .font(.system(size: 36, weight: .bold))
                                    .foregroundColor(.parentodoPinkDark)
                            }
                        }

                        Text("頑張っていますね！")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 8)

                    // Stats (Figma labels)
                    VStack(spacing: 0) {
                        StatRow(label: "全てのやったこと", value: "\(HardcodedData.completedTodos)/\(HardcodedData.totalTodos)")
                        Divider().padding(.leading, 16)
                        StatRow(label: "削除したやること", value: "\(HardcodedData.completedTodos)/\(HardcodedData.totalTodos)")
                    }
                    .background(Color.white)
                    .cornerRadius(12)
                    .padding(.horizontal, 16)

                    // Member stats
                    VStack(spacing: 0) {
                        ForEach(HardcodedData.memberStats, id: \.name) { stat in
                            MemberStatRow(
                                name: stat.name,
                                avatarStyle: HardcodedData.avatarStyleForAssignee(stat.name),
                                completed: stat.completed,
                                total: stat.total
                            )
                            if stat.name != HardcodedData.memberStats.last?.name {
                                Divider().padding(.leading, 60)
                            }
                        }
                    }
                    .padding(.horizontal, 16)

                    // Todo set stats
                    VStack(spacing: 0) {
                        ForEach(HardcodedData.todoSets) { todoSet in
                            HStack(spacing: 12) {
                                TodoSetImageView(todoSet: todoSet, size: 32)

                                Text(todoSet.title)
                                    .font(.system(size: 15))
                                    .foregroundColor(.primary)

                                Spacer()

                                Text("\(HardcodedData.completedTodos)/\(HardcodedData.totalTodos)")
                                    .font(.system(size: 14))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)

                            if todoSet.id != HardcodedData.todoSets.last?.id {
                                Divider().padding(.leading, 52)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 32)
            }
            .background(Color.parentodoBg)
            .navigationTitle("完了状況")
        }
    }
}

// MARK: - Period Filter

enum StatusPeriod: String, CaseIterable, Identifiable {
    case all = "全期間"
    case thisYear = "今年"
    case thisMonth = "今月"
    case thisWeek = "今週"

    var id: String { rawValue }
}

// MARK: - Stat Row

struct StatRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 15))
                .foregroundColor(.primary)
            Spacer()
            Text(value)
                .font(.system(size: 15))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - Member Stat Row

struct MemberStatRow: View {
    let name: String
    let avatarStyle: FamilyMember.FamilyAvatarStyle
    let completed: Int
    let total: Int

    var body: some View {
        HStack(spacing: 12) {
            AvatarImageView(style: avatarStyle, size: 36)

            Text(name)
                .font(.system(size: 15))
                .foregroundColor(.primary)

            Spacer()

            Text("\(completed)/\(total)")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
    }
}
