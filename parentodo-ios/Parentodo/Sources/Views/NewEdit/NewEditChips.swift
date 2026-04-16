import SwiftUI

// MARK: - Selectable Chip (unified)

struct SelectableChip: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .chipStyle(isSelected: isSelected)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Chip Style Modifier

private struct ChipStyleModifier: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .foregroundColor(
                isSelected ? .white : .primary.opacity(0.7)
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(
                    isSelected
                        ? Color.parentodoPinkDark : Color.white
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
            HStack(spacing: 4) {
                if portion == .specificDate {
                    Image(systemName: "calendar")
                        .font(.system(size: 12))
                }
                Text(portion.rawValue)
                    .font(.system(size: 14, weight: .medium))
            }
            .chipStyle(isSelected: isSelected)
        }
        .accessibilityLabel(portion.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
