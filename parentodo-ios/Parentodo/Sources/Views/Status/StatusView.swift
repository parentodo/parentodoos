import SwiftUI

// Spec §7 page frame, §6.11 title top (32 above a 36pt row, as DSNavigationHeader on Guides),
// §6.9 period segments, §6.6 status rows. Figma 23_status: the percentage and
// the encouragement line (1:4811) sit 17 below the segments and above the rows, and every row is
// the same §6.6 row.

struct StatusView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedPeriod: StatusPeriod
    @State private var showsArchived = false

    init(period: StatusPeriod = .all) {
        _selectedPeriod = State(initialValue: period)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(AppStrings.home("status.title", defaultValue: "Completion Status"))
                    .dsText(.titlePage)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, minHeight: DSControlHeight.iconCell, alignment: .leading)
                    .padding(.top, DSSpacing.space32)

                DSSegmentedControl(
                    selection: $selectedPeriod,
                    segments: StatusPeriod.allCases.map { period in
                        DSSegment(period, title: period.displayName, accessibilityIdentifier: periodIdentifier(period))
                    }
                )
                .padding(.top, DSSpacing.space24)

                percentage(store.statusSummary(for: selectedPeriod))
                    .padding(.top, DSSpacing.space16)

                rows
                    .padding(.top, DSSpacing.space16)
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.bottom, DSSpacing.space32)
        }
        .background(DSColor.surfacePage)
        .sheet(isPresented: $showsArchived) {
            ArchivedTodosView(period: selectedPeriod)
                .analyticsScreen(.sheetArchived)
        }
    }

    /// Figma 1:4811: the percentage line and the encouragement line, 4 apart (auto-layout gap -4).
    private func percentage(_ summary: StatusSummary) -> some View {
        VStack(spacing: -DSSpacing.space4) {
            Text("\(summary.percentage)%")
                .dsText(.displayValue)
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
                identifier: "status-archived-value",
                open: (identifier: "status-archived-row", action: { showsArchived = true })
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

/// A §6.6 status row with a count. With `open`, the row is a button and ends in the Figma
/// chevron (23_status 1:4814). The count keeps its own identifier inside the button.
struct StatRow: View {
    let label: String
    let value: String
    var identifier: String = ""
    var open: (identifier: String, action: () -> Void)?

    var body: some View {
        if let open {
            Button(action: open.action) { row(chevron: true) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(open.identifier)
        } else {
            row(chevron: false)
        }
    }

    private func row(chevron: Bool) -> some View {
        DSListRow(label, style: .status) {
            HStack(spacing: DSSpacing.space12) {
                Text(value)
                    .dsText(.titleCard, ink: .heading)
                    .accessibilityIdentifier(identifier)
                if chevron {
                    DSChevronGlyph(direction: .trailing)
                }
            }
        }
        .contentShape(Rectangle())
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

    private static let photoDiameter = DSAvatarSize.row.pictureDiameter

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
