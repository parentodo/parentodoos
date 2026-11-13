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
        VStack(alignment: .leading, spacing: DSSpacing.gapXs) {
            header
                .frame(minHeight: SettingSectionLayout.titleRowHeight)
            rows
        }
        .padding(.horizontal, DSSpacing.componentPaddingXMd)
        .padding(.vertical, DSSpacing.gapSm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .fill(Color.onboardingSurfaceElevated)
        )
    }
}

struct SettingTitleRow<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: DSSpacing.gapSm) {
            Text(title)
                .font(.zenMaru(14, relativeTo: .body))
                .foregroundColor(Color.onboardingBodyText)
            Spacer()
            trailing
        }
    }
}

struct SettingCountLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.zenMaru(16, relativeTo: .body))
            .foregroundColor(Color.onboardingMutedInk)
    }
}

struct SettingAddPillButton: View {
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .parentodoFont(11, weight: .bold)
                .foregroundColor(Color.onboardingPrimaryActionForeground)
                .frame(
                    width: SettingSectionLayout.addButtonSide,
                    height: SettingSectionLayout.addButtonSide
                )
                .background(Circle().fill(Color.onboardingPrimaryActionBackground))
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
                .font(.zenMaruMedium(14, relativeTo: .body))
                .foregroundColor(
                    isProminent ? Color.onboardingPrimaryActionForeground : Color.onboardingBodyText
                )
                .padding(.horizontal, DSSpacing.componentPaddingYSm)
                .frame(
                    minWidth: SettingSectionLayout.capsuleWidth,
                    minHeight: SettingSectionLayout.capsuleHeight
                )
                .background(
                    Capsule().fill(
                        isProminent ? Color.onboardingPrimaryActionBackground : Color.onboardingFillMuted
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
                .parentodoFont(13, weight: .semibold)
                .foregroundColor(Color.onboardingMutedInk)
                .frame(
                    width: SettingSectionLayout.orderButtonSide,
                    height: SettingSectionLayout.orderButtonSide
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
