import SwiftUI

// Spec §7 page frame, §6.9 period segments, §6.6 status rows. Every row is the same §6.6 row, as
// Figma 23_status draws it. The ring is app-only (Figma shows the percentage alone).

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

                progress(store.statusSummary(for: selectedPeriod))
                    .padding(.top, DSSpacing.space16)

                rows
                    .padding(.top, DSSpacing.space16)
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.bottom, DSSpacing.space32)
        }
        .background(DSColor.surfacePage)
    }

    private func progress(_ summary: StatusSummary) -> some View {
        VStack(spacing: DSSpacing.space12) {
            ZStack {
                Circle()
                    .stroke(StatusRing.track, lineWidth: StatusRing.lineWidth)
                Circle()
                    .trim(from: 0, to: summary.ratio)
                    .stroke(DSColor.iconPrimary, style: StrokeStyle(lineWidth: StatusRing.lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(summary.percentage)%")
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
                    summary.percentage
                )
            )
            .accessibilityIdentifier("status-percentage")

            Text(AppStrings.home("status.encouragement", defaultValue: "You're doing great!"))
                .dsText(.bodySmall, ink: .secondary)
        }
    }

    private var rows: some View {
        let summary = store.statusSummary(for: selectedPeriod)
        let guideStats = store.guideStats(for: selectedPeriod)
        return VStack(spacing: 0) {
            StatRow(
                label: AppStrings.home("status.all_completed", defaultValue: "All Completed"),
                value: summary.completedValue,
                identifier: "status-completed-value"
            )
            StatRow(
                label: AppStrings.home("status.archived_todos", defaultValue: "Archived Todos"),
                value: summary.archivedValue,
                identifier: "status-archived-value"
            )
            ForEach(store.memberStats(for: selectedPeriod), id: \.id) { stat in
                MemberStatRow(
                    name: stat.name,
                    avatarStyle: avatarStyle(for: stat.id),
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

    /// A Member's own avatar. Family and undetermined Todos belong to no Member, so they get none.
    private func avatarStyle(for subject: StatSubject) -> FamilyMember.FamilyAvatarStyle? {
        switch subject {
        case .member(let id): store.membersById[id.raw]?.avatarStyle ?? .baby
        case .family, .undetermined: nil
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

/// The app-only completion ring. No spec size exists, so it keeps its pre-restyle metrics. The
/// track is the Status frame's chevron ink (Figma 1:4821), so the remainder reads at 4.9:1 on white.
private enum StatusRing {
    static let diameter: CGFloat = 140
    static let lineWidth: CGFloat = 12
    static let track = DSColor.inkBody
}

/// "N of M completed" for VoiceOver, in place of reading the "N/M" text as a fraction.
private func completionLabel(completed: Int, total: Int) -> String {
    String(
        format: AppStrings.home("status.member.accessibility.value", defaultValue: "%d of %d completed"),
        completed,
        total
    )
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
                .accessibilityLabel(completionLabel(completed: stat.completed, total: stat.total))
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

// MARK: - Member Stat Row

/// A §6.6 status row for a Member, or for the family when `avatarStyle` is nil. The family gets a
/// glyph tile in the Guide thumbnail's shape, so it does not read as one more Member.
struct MemberStatRow: View {
    let name: String
    let avatarStyle: FamilyMember.FamilyAvatarStyle?
    let completed: Int
    let total: Int
    var identifier: String = ""

    private static let photoDiameter = DSAvatarSize.row.diameter - DSFeltWidth.avatar * 2

    var body: some View {
        DSListRow(name, style: .status) {
            if let avatarStyle {
                DSAvatar(size: .row) {
                    AvatarImageView(style: avatarStyle, size: Self.photoDiameter)
                }
            } else {
                DSThumbnail(size: .guide) {
                    Image(systemName: "person.2.fill")
                        .symbolFont(DSGlyphSize.small)
                        .foregroundStyle(DSColor.inkBody)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(DSColor.fillMuted)
                        .accessibilityHidden(true)
                }
            }
        } trailing: {
            Text("\(completed)/\(total)")
                .dsText(.bodySmall, ink: .heading)
                .accessibilityLabel(completionLabel(completed: completed, total: total))
                .accessibilityIdentifier(identifier)
        }
    }
}
