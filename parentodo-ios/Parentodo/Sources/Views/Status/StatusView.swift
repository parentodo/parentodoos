import SwiftUI

struct StatusView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedPeriod: StatusPeriod = .thisMonth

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
                            .trim(from: 0, to: store.completionRatio)
                            .stroke(Color.parentodoPinkDark, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                            .frame(width: 140, height: 140)
                            .rotationEffect(.degrees(-90))

                        Text("\(store.completionPercentage)%")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundColor(.parentodoText)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Completion progress")
                    .accessibilityValue("\(store.completionPercentage) percent")

                    Text("You're doing great!")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.parentodoTextSecondary)
                }

                // Stats rows
                VStack(spacing: 0) {
                    StatRow(
                        label: "All Completed",
                        value: "\(store.completedCount)/\(store.totalCount)"
                    )
                    Divider().padding(.leading, 16)
                    StatRow(label: "Deleted Todos", value: "\(store.deletedCount)/\(store.totalCount)")
                }
                .padding(.horizontal, 16)

                // Member stats with progress bars
                VStack(spacing: 0) {
                    let stats = store.memberStats()
                    ForEach(Array(stats.enumerated()), id: \.element.name) { index, stat in
                        MemberStatRow(
                            name: stat.name,
                            avatarStyle: store.members.first { $0.name == stat.name }?.avatarStyle ?? .baby,
                            completed: stat.completed,
                            total: stat.total
                        )
                        if index < stats.count - 1 {
                            Divider().padding(.leading, 60)
                        }
                    }
                }
                .padding(.horizontal, 16)

                // Guide stats
                VStack(spacing: 0) {
                    ForEach(Array(store.availableGuides.enumerated()), id: \.element.id) { index, guide in
                        HStack(spacing: 12) {
                            Text(guide.icon)
                                .font(.system(size: 24))
                                .frame(width: 32, height: 32)

                            Text(guide.title)
                                .font(.system(size: 15))
                                .foregroundColor(.parentodoText)

                            Spacer()

                            Text("\(store.completedCount)/\(store.totalCount)")
                                .font(.system(size: 14))
                                .foregroundColor(.parentodoTextSecondary)
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)

                        if index < store.availableGuides.count - 1 {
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
