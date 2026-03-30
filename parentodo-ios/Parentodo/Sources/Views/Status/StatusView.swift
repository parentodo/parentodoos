import SwiftUI

struct StatusView: View {
    @State private var selectedPeriod: StatusPeriod = .thisMonth
    @State private var viewModel = StatusViewModel()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 20) {
                // Inline title (Figma: ~20pt, not iOS large NavigationTitle)
                Text("Completion Status")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.parentodoText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                // Period filter tabs (Figma: 全期間 / 今年 / 今月 / 今週)
                HStack(spacing: 0) {
                    ForEach(StatusPeriod.allCases) { period in
                        Button {
                            selectedPeriod = period
                        } label: {
                            Text(period.rawValue)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(selectedPeriod == period ? .white : .parentodoTextSecondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule()
                                        .fill(selectedPeriod == period ? Color.parentodoPinkDark : Color.clear)
                                )
                        }
                    }
                }

                // Progress ring
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .stroke(Color.gray.opacity(0.15), lineWidth: 12)
                            .frame(width: 140, height: 140)

                        Circle()
                            .trim(from: 0, to: viewModel.completionRatio)
                            .stroke(Color.parentodoPinkDark, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                            .frame(width: 140, height: 140)
                            .rotationEffect(.degrees(-90))

                        Text("\(viewModel.completionPercentage)%")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundColor(.parentodoText)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Completion progress")
                    .accessibilityValue("\(viewModel.completionPercentage) percent")

                    Text("You're doing great!")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.parentodoTextSecondary)
                }

                // Stats rows
                VStack(spacing: 0) {
                    StatRow(
                        label: "All Completed",
                        value: "\(HardcodedData.completedTodos)/\(HardcodedData.totalTodos)"
                    )
                    Divider().padding(.leading, 16)
                    StatRow(label: "Deleted Todos", value: "\(HardcodedData.deletedTodos)/\(HardcodedData.totalTodos)")
                }
                .padding(.horizontal, 16)

                // Member stats with progress bars (Figma shows pink bars)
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
                                .foregroundColor(.parentodoText)

                            Spacer()

                            Text("\(HardcodedData.completedTodos)/\(HardcodedData.totalTodos)")
                                .font(.system(size: 14))
                                .foregroundColor(.parentodoTextSecondary)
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
    }
}

// MARK: - Period Filter

enum StatusPeriod: String, CaseIterable, Identifiable {
    case all = "All Time"
    case thisYear = "This Year"
    case thisMonth = "This Month"
    case thisWeek = "This Week"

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
                .foregroundColor(.parentodoText)
            Spacer()
            Text(value)
                .font(.system(size: 15))
                .foregroundColor(.parentodoTextSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - Member Stat Row (with progress bar)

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
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.parentodoText)
                    Spacer()
                    Text("\(completed)/\(total)")
                        .font(.system(size: 14))
                        .foregroundColor(.parentodoTextSecondary)
                }

                // Pink progress bar (Figma)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.gray.opacity(0.12))
                            .frame(height: 8)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.parentodoPinkDark)
                            .frame(width: geo.size.width * progress, height: 8)
                    }
                }
                .frame(height: 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name) progress")
                .accessibilityValue("\(completed) of \(total)")
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
    }
}
