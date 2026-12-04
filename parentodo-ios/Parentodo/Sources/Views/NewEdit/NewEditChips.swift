import SwiftUI

// MARK: - Selectable Chip (unified)

struct SelectableChip: View {
    let label: String
    let isSelected: Bool
    /// A language-stable identifier; the label default moves with the app language.
    var identifier: String = ""
    let action: () -> Void

    var body: some View {
        DSChip(
            .option(label, isSelected: isSelected),
            accessibilityIdentifier: identifier.isEmpty ? "edit-chip-\(label)" : identifier,
            action: action
        )
    }
}

// MARK: - Portion Chip (calendar icon variant)

struct PortionChip: View {
    let portion: MonthPortionSelection
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.space4) {
                if portion == .specificDate {
                    Image(systemName: "calendar")
                        .symbolFont(DSGlyphSize.small)
                        .accessibilityHidden(true)
                }
                Text(portion.rawValue)
            }
            .dsText(.body, ink: isSelected ? .onPrimary : .secondary)
            .padding(.horizontal, DSSpacing.space20)
            .frame(minWidth: DSComponentWidth.optionChipMin, minHeight: DSControlHeight.field)
            .dsSurface(.optionChip(isSelected: isSelected))
            .opacity(isEnabled ? 1 : DSOpacity.disabled)
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(portion.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("edit-portion-\(portion.rawValue)")
    }
}
