import SwiftUI

// Spec §6.5: settings sections are flat lists, not cards. Each is a `DSSectionHeader(.setting)`
// over `DSListRow(.setting)` rows. The two views here cover what the catalog has no piece for.

/// A §6.6 settings row with a second line under the title (archived Member, Guide subjects).
/// `DSListRow` has no slot under the title, so this rebuilds its 60pt line and divider.
struct SettingDetailRow<Leading: View, Trailing: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DSSpacing.space8) {
                leading
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .dsText(.body, ink: .heading)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .dsText(.caption, ink: .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .frame(minHeight: DSControlHeight.row)
            Rectangle().fill(.clear)
                .frame(height: DSLineWidth.divider)
                .dsSurface(.divider)
                .accessibilityHidden(true)
        }
    }
}

/// The 60pt outlined box under the lists (Figma 1:4625, 1:4626): the input-row outline at
/// `radius.control` with a centred label.
struct SettingFooterLabel: View {
    let title: String
    var ink: DSInk = .secondary

    var body: some View {
        Text(title)
            .dsText(.body, ink: ink)
            .frame(maxWidth: .infinity, minHeight: DSControlHeight.row)
            .dsSurface(.field(.idle))
            .contentShape(Rectangle())
    }
}
