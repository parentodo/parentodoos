import SwiftUI

struct StatusView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedPeriod: StatusPeriod = .thisMonth

    var body: some View {
        ScrollView {
            LazyVStack(spacing: DSSpacing.space20) {
                // Inline title (Figma: ~20pt, not iOS large NavigationTitle)
                Text(AppStrings.home("status.title", defaultValue: "Completion Status"))
                    .font(.zenMaru(DSFont.titlePage, relativeTo: .title3))
                    .foregroundColor(DSColor.inkHeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.top, DSSpacing.space8)

                // Period filter tabs (Figma: 全期間 / 今年 / 今月 / 今週)
                HStack(spacing: 0) {
                    ForEach(StatusPeriod.allCases) { period in
                        Button {
                            selectedPeriod = period
                        } label: {
                            Text(period.displayName)
                                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                                .foregroundColor(
                                    selectedPeriod == period
                                        ? DSColor.inkHeading
                                        : DSColor.inkSecondary
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, DSSpacing.space8)
                                .background(
                                    Capsule()
                                        .fill(selectedPeriod == period ? DSColor.fillMuted : Color.clear)
                                )
                        }
                        .accessibilityIdentifier(
                            "status-period-\(period.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))"
                        )
                    }
                }

                // Progress ring
                VStack(spacing: DSSpacing.space12) {
                    ZStack {
                        Circle()
                            .stroke(Color.gray.opacity(0.15), lineWidth: 12)
                            .frame(width: 140, height: 140)

                        Circle()
                            .trim(from: 0, to: store.completionRatio(for: selectedPeriod))
                            .stroke(DSColor.fillPrimary, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                            .frame(width: 140, height: 140)
                            .rotationEffect(.degrees(-90))

                        Text("\(store.completionPercentage(for: selectedPeriod))%")
                            .font(.zenMaru(DSFont.displayValue, relativeTo: .largeTitle))
                            .foregroundColor(DSColor.inkHeading)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        AppStrings.home("status.accessibility.progress", defaultValue: "Completion progress")
                    )
                    .accessibilityValue(
                        String(
                            format: AppStrings.home("status.accessibility.percent", defaultValue: "%d percent"),
                            store.completionPercentage(for: selectedPeriod)
                        )
                    )
                    .accessibilityIdentifier("status-percentage")

                    Text(AppStrings.home("status.encouragement", defaultValue: "You're doing great!"))
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                        .foregroundColor(DSColor.inkSecondary)
                }

                // Stats rows
                VStack(spacing: 0) {
                    StatRow(
                        label: AppStrings.home("status.all_completed", defaultValue: "All Completed"),
                        value: "\(store.completedCount(for: selectedPeriod))/\(store.totalCount(for: selectedPeriod))",
                        identifier: "status-completed-value"
                    )
                    Divider().padding(.leading, DSSpacing.space16)
                    StatRow(
                        label: AppStrings.home("status.archived_todos", defaultValue: "Archived Todos"),
                        value: "\(store.deletedCount(for: selectedPeriod))/\(store.totalCount(for: selectedPeriod))",
                        identifier: "status-archived-value"
                    )
                }
                .padding(.horizontal, DSSpacing.space16)

                // Member stats with progress bars
                VStack(spacing: 0) {
                    let stats = store.memberStats(for: selectedPeriod)
                    ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                        MemberStatRow(
                            name: stat.name,
                            avatarStyle: stat.id.memberId.flatMap { store.membersById[$0.raw] }?.avatarStyle ?? .baby,
                            completed: stat.completed,
                            total: stat.total,
                            identifier: memberStatIdentifier(stat.id)
                        )
                        if index < stats.count - 1 {
                            Divider().padding(.leading, 60)
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.space16)

                // Guide stats
                VStack(spacing: 0) {
                    ForEach(Array(store.availableGuides.enumerated()), id: \.element.id) { index, guide in
                        GuideStatRow(
                            guide: guide,
                            stat: store.guideStats(for: selectedPeriod)[guide.id] ?? (0, 0)
                        )

                        if index < store.availableGuides.count - 1 {
                            Divider().padding(.leading, 52)
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.space16)
            }
            .padding(.bottom, DSSpacing.space32)
        }
        .background(DSColor.surfacePage)
    }

    private func memberStatIdentifier(_ subject: StatSubject) -> String {
        switch subject {
        case .member(let id): "status-member-value-member-\(id.raw)"
        case .family: "status-member-value-family"
        case .undetermined: "status-member-value-undetermined"
        }
    }
}

// MARK: - Guide Stat Row

private struct GuideStatRow: View {
    let guide: Guide
    let stat: (completed: Int, total: Int)

    var body: some View {
        HStack(spacing: DSSpacing.space12) {
            GuideGlyphIcon(guideId: guide.id, size: 20)
                .frame(width: 32, height: 32)

            Text(guide.displayTitle)
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundColor(DSColor.inkHeading)

            Spacer()

            Text("\(stat.completed)/\(stat.total)")
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .foregroundColor(DSColor.inkSecondary)
                .accessibilityIdentifier("status-guide-value-\(guide.id)")
        }
        .padding(.vertical, DSSpacing.space10)
        .padding(.horizontal, DSSpacing.space8)
    }
}

// MARK: - Stat Row

struct StatRow: View {
    let label: String
    let value: String
    var identifier: String = ""

    var body: some View {
        HStack {
            Text(label)
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundColor(DSColor.inkHeading)
            Spacer()
            Text(value)
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundColor(DSColor.inkSecondary)
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, DSSpacing.space16)
        .padding(.vertical, 14)
    }
}

// MARK: - Member Stat Row (with progress bar)

struct MemberStatRow: View {
    let name: String
    let avatarStyle: FamilyMember.FamilyAvatarStyle
    let completed: Int
    let total: Int
    var identifier: String = ""

    private var progress: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    var body: some View {
        HStack(spacing: DSSpacing.space12) {
            AvatarImageView(style: avatarStyle, size: 36)

            VStack(alignment: .leading, spacing: DSSpacing.space6) {
                HStack {
                    Text(name)
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .foregroundColor(DSColor.inkHeading)
                    Spacer()
                    Text("\(completed)/\(total)")
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                        .foregroundColor(DSColor.inkSecondary)
                        .accessibilityIdentifier(identifier)
                }

                // Pink progress bar (Figma)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.gray.opacity(0.12))
                            .frame(height: 8)

                        Capsule()
                            .fill(DSColor.fillPrimary)
                            .frame(width: geo.size.width * progress, height: 8)
                    }
                }
                .frame(height: 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    String(
                        format: AppStrings.home("status.member.accessibility.progress", defaultValue: "%@ progress"),
                        name
                    )
                )
                .accessibilityValue(
                    String(
                        format: AppStrings.home(
                            "status.member.accessibility.value",
                            defaultValue: "%d of %d completed"
                        ),
                        completed,
                        total
                    )
                )
            }
        }
        .padding(.vertical, DSSpacing.space10)
        .padding(.horizontal, DSSpacing.space8)
    }
}
