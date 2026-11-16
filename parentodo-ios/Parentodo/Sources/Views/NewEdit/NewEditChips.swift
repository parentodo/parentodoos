import SwiftUI

// MARK: - Selectable Chip (unified)

struct SelectableChip: View {
    let label: String
    let isSelected: Bool
    /// A language-stable identifier; the label default moves with the app language.
    var identifier: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                .chipStyle(isSelected: isSelected)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier.isEmpty ? "edit-chip-\(label)" : identifier)
    }
}

// MARK: - Chip Style Modifier

private struct ChipStyleModifier: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .foregroundColor(
                isSelected ? DSColor.inkOnPrimary : .primary.opacity(0.7)
            )
            .padding(.horizontal, 14)
            .padding(.vertical, DSSpacing.space8)
            .background(
                Capsule().fill(
                    isSelected
                        ? DSColor.fillPrimary : DSColor.surfacePage
                )
            )
            .overlay(
                Capsule().stroke(
                    isSelected
                        ? Color.clear : Color.gray.opacity(0.25),
                    lineWidth: 1
                )
            )
    }
}

extension View {
    func chipStyle(isSelected: Bool) -> some View {
        modifier(ChipStyleModifier(isSelected: isSelected))
    }
}

// MARK: - Portion Chip (calendar icon variant)

struct PortionChip: View {
    let portion: MonthPortionSelection
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.space4) {
                if portion == .specificDate {
                    Image(systemName: "calendar")
                        .symbolFont(12)
                        .accessibilityHidden(true)
                }
                Text(portion.rawValue)
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
            }
            .chipStyle(isSelected: isSelected)
        }
        .accessibilityLabel(portion.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("edit-portion-\(portion.rawValue)")
    }
}
