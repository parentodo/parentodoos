import SwiftUI

// MARK: - Figma 1:4416 card primitives

enum SettingSectionLayout {
    static let titleRowHeight: CGFloat = 26
    static let addButtonSide: CGFloat = 18
    static let avatarSize: CGFloat = 32
    static let rowHeight = DSControlHeight.row
    static let capsuleWidth: CGFloat = 64
    static let capsuleHeight: CGFloat = 40
    static let orderButtonSide: CGFloat = 32
    static let compactTextSpacing: CGFloat = 2
}

struct SettingSectionCard<Header: View, Rows: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space4) {
            header
                .frame(minHeight: SettingSectionLayout.titleRowHeight)
            rows
        }
        .padding(.horizontal, DSSpacing.space16)
        .padding(.vertical, DSSpacing.space8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .fill(DSColor.surfacePage)
        )
    }
}

struct SettingTitleRow<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            Text(title)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                .foregroundColor(DSColor.inkBody)
            Spacer()
            trailing
        }
    }
}

struct SettingCountLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.zenMaru(DSFont.body, relativeTo: .body))
            .foregroundColor(DSColor.inkSecondary)
    }
}

struct SettingAddPillButton: View {
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .symbolFont(11, weight: .bold)
                .foregroundColor(DSColor.inkOnPrimary)
                .frame(
                    width: SettingSectionLayout.addButtonSide,
                    height: SettingSectionLayout.addButtonSide
                )
                .background(Circle().fill(DSColor.fillPrimary))
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct SettingActionCapsule: View {
    let title: String
    var isProminent: Bool = false
    var role: ButtonRole?
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                .foregroundColor(
                    isProminent ? DSColor.inkOnPrimary : DSColor.inkBody
                )
                .padding(.horizontal, DSSpacing.space8)
                .frame(
                    minWidth: SettingSectionLayout.capsuleWidth,
                    minHeight: SettingSectionLayout.capsuleHeight
                )
                .background(
                    Capsule().fill(
                        isProminent ? DSColor.fillPrimary : DSColor.fillMuted
                    )
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct SettingOrderButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .symbolFont(13, weight: .semibold)
                .foregroundColor(DSColor.inkSecondary)
                .frame(
                    width: SettingSectionLayout.orderButtonSide,
                    height: SettingSectionLayout.orderButtonSide
                )
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
