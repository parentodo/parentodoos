import SwiftUI

// Spec §7 page frame, §6.9 period segments, §6.6 status rows. The ring and the Member progress
// bars are app-only (Figma shows the percentage alone) and stay per baseline §5.1.

struct StatusView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedPeriod: StatusPeriod

    init(period: StatusPeriod = .thisMonth) {
        _selectedPeriod = State(initialValue: period)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(AppStrings.home("status.title", defaultValue: "Completion Status"))
                    .dsText(.titlePage)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, DSSpacing.space8)

                DSSegmentedControl(
                    selection: $selectedPeriod,
                    segments: StatusPeriod.allCases.map { period in
                        DSSegment(period, title: period.displayName, accessibilityIdentifier: periodIdentifier(period))
                    }
                )
                .padding(.top, DSSpacing.space24)

                progress
                    .padding(.top, DSSpacing.space16)

                rows
                    .padding(.top, DSSpacing.space16)
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.bottom, DSSpacing.space32)
        }
        .background(DSColor.surfacePage)
    }

    private var progress: some View {
        VStack(spacing: DSSpacing.space12) {
            ZStack {
                Circle()
                    .stroke(DSColor.fillToggleOff, lineWidth: StatusRing.lineWidth)
                Circle()
                    .trim(from: 0, to: store.completionRatio(for: selectedPeriod))
                    .stroke(DSColor.iconPrimary, style: StrokeStyle(lineWidth: StatusRing.lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(store.completionPercentage(for: selectedPeriod))%")
                    .dsText(.displayValue)
            }
            .frame(width: StatusRing.diameter, height: StatusRing.diameter)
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
                .dsText(.bodySmall, ink: .secondary)
        }
    }

    private var rows: some View {
        let total = store.totalCount(for: selectedPeriod)
        let guideStats = store.guideStats(for: selectedPeriod)
        return VStack(spacing: 0) {
            StatRow(
                label: AppStrings.home("status.all_completed", defaultValue: "All Completed"),
                value: "\(store.completedCount(for: selectedPeriod))/\(total)",
                identifier: "status-completed-value"
            )
            StatRow(
                label: AppStrings.home("status.archived_todos", defaultValue: "Archived Todos"),
                value: "\(store.deletedCount(for: selectedPeriod))/\(total)",
                identifier: "status-archived-value"
            )
            ForEach(store.memberStats(for: selectedPeriod), id: \.id) { stat in
                MemberStatRow(
                    name: stat.name,
                    avatarStyle: stat.id.memberId.flatMap { store.membersById[$0.raw] }?.avatarStyle ?? .baby,
                    completed: stat.completed,
                    total: stat.total,
                    identifier: memberStatIdentifier(stat.id)
                )
            }
            ForEach(store.statusGuides) { guide in
                GuideStatRow(guide: guide, stat: guideStats[guide.id] ?? (0, 0))
            }
        }
    }

    private func periodIdentifier(_ period: StatusPeriod) -> String {
        "status-period-\(period.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))"
    }

    private func memberStatIdentifier(_ subject: StatSubject) -> String {
        switch subject {
        case .member(let id): "status-member-value-member-\(id.raw)"
        case .family: "status-member-value-family"
        case .undetermined: "status-member-value-undetermined"
        }
    }
}

/// The app-only completion ring. No spec size exists, so it keeps its pre-restyle metrics.
private enum StatusRing {
    static let diameter: CGFloat = 140
    static let lineWidth: CGFloat = 12
    static let barHeight: CGFloat = 8
}

// MARK: - Guide Stat Row

private struct GuideStatRow: View {
    let guide: Guide
    let stat: (completed: Int, total: Int)

    var body: some View {
        DSListRow(guide.displayTitle, style: .status) {
            DSThumbnail(size: .guide) {
                GuideGlyphIcon(guideId: guide.id, size: DSGlyphSize.regular)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DSColor.fillMuted)
            }
        } trailing: {
            Text("\(stat.completed)/\(stat.total)")
                .dsText(.bodySmall, ink: .heading)
                .accessibilityIdentifier("status-guide-value-\(guide.id)")
        }
    }
}

// MARK: - Stat Row

struct StatRow: View {
    let label: String
    let value: String
    var identifier: String = ""

    var body: some View {
        DSListRow(label, style: .status) {
            Text(value)
                .dsText(.titleCard, ink: .heading)
                .accessibilityIdentifier(identifier)
        }
    }
}

// MARK: - Member Stat Row (with progress bar)

/// A §6.6 status row with the app's progress bar under the name, so it lays out the row from
/// the same tokens as `DSListRow` instead of using it (the row has no slot below the title).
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

    private static let photoDiameter = DSAvatarSize.row.diameter - DSFeltWidth.avatar * 2

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DSSpacing.space8) {
                DSAvatar(size: .row) {
                    AvatarImageView(style: avatarStyle, size: Self.photoDiameter)
                }
                VStack(alignment: .leading, spacing: DSSpacing.space6) {
                    HStack(spacing: DSSpacing.space8) {
                        Text(name)
                            .dsText(.body, ink: .heading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(completed)/\(total)")
                            .dsText(.bodySmall, ink: .heading)
                            .accessibilityIdentifier(identifier)
                    }
                    progressBar
                }
            }
            .frame(minHeight: DSControlHeight.row)
            Rectangle().fill(.clear)
                .frame(height: DSLineWidth.divider)
                .dsSurface(.divider)
                .accessibilityHidden(true)
        }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(DSColor.fillToggleOff)
                Capsule()
                    .fill(DSColor.iconPrimary)
                    .frame(width: geo.size.width * progress)
            }
        }
        .frame(height: StatusRing.barHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(
                format: AppStrings.home("status.member.accessibility.progress", defaultValue: "%@ progress"),
                name
            )
        )
        .accessibilityValue(
            String(
                format: AppStrings.home("status.member.accessibility.value", defaultValue: "%d of %d completed"),
                completed,
                total
            )
        )
    }
}
