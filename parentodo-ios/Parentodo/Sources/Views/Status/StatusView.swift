import SwiftUI

struct StatusView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Overall progress
                    VStack(spacing: 16) {
                        // Progress ring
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

                        // Encouragement
                        Text("頑張っていますね！")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(.parentodoPinkDark)
                    }
                    .padding(.top, 24)

                    // Statistics
                    VStack(spacing: 12) {
                        StatRow(label: "全体完了", value: "\(HardcodedData.completedTodos)/\(HardcodedData.totalTodos)")
                        StatRow(label: "削除済み", value: "\(HardcodedData.deletedTodos)")
                    }
                    .padding(.horizontal, 24)

                    Divider()
                        .padding(.horizontal, 24)

                    // Member stats - with felt doll avatars
                    VStack(alignment: .leading, spacing: 16) {
                        Text("メンバー別")
                            .font(.system(size: 16, weight: .bold))
                            .padding(.horizontal, 24)

                        ForEach(HardcodedData.memberStats, id: \.name) { stat in
                            MemberStatRow(
                                name: stat.name,
                                avatarStyle: HardcodedData.avatarStyleForAssignee(stat.name),
                                completed: stat.completed,
                                total: stat.total
                            )
                        }
                    }
                }
                .padding(.bottom, 32)
            }
            .background(Color.parentodoBg)
            .navigationTitle("ステータス")
        }
    }
}

// MARK: - Stat Row

struct StatRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 16))
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 16, weight: .semibold))
        }
        .padding(16)
        .background(Color.white)
        .cornerRadius(12)
    }
}

// MARK: - Member Stat Row

struct MemberStatRow: View {
    let name: String
    let avatarStyle: FamilyMember.FamilyAvatarStyle
    let completed: Int
    let total: Int

    private var progress: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    var body: some View {
        HStack(spacing: 12) {
            AvatarImageView(style: avatarStyle, size: 36)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(name)
                        .font(.system(size: 16, weight: .medium))
                    Spacer()
                    Text("\(completed)/\(total)")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.gray.opacity(0.15))
                            .frame(height: 8)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.parentodoPinkDark)
                            .frame(width: geo.size.width * progress, height: 8)
                    }
                }
                .frame(height: 8)
            }
        }
        .padding(.horizontal, 24)
    }
}
