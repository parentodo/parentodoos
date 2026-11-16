import SwiftUI

// Spec §6.8 chips and §6.3 tag. A chip is static when `action` is nil and a button otherwise.
// Selection comes from the caller as a value, and the chip never stores it. Disabled comes
// from `.disabled(_:)` and dims the whole chip to `DSOpacity.disabled`.
//
//   DSChip(.time(time: "9:00", date: "11/15", weekday: "土"), accessibilityIdentifier: "todo-row-time-\(id)")
//   DSChip(.option("男の子", isSelected: gender == .boy), accessibilityIdentifier: "child-gender-boy") {
//       gender = .boy
//   }
//   DSChip(.header("全選択"), accessibilityIdentifier: "home-select-all") { selectAll() }
//   DSTag("毎週")

struct DSChip: View {
    enum Kind: Equatable, Sendable {
        /// Main row time chip, 24 tall, `fill.muted`. Date and weekday are optional.
        case time(time: String, date: String? = nil, weekday: String? = nil)
        /// Guide detail date chip, 24 tall, `fill.muted`.
        case date(String)
        /// NewEdit date/option chip, 72x52 or wider, radius 20. Selected: `fill.primary` with
        /// `ink.onPrimary` (D-30). Unselected: `surface.page`, `stroke.control`, `ink.secondary` (D-08).
        case option(String, isSelected: Bool)
        /// Selection-mode header chip, 24 tall, `fill.muted`, `ink.body`.
        case header(String)
    }

    private let kind: Kind
    private let accessibilityIdentifier: String
    private let action: (() -> Void)?

    init(_ kind: Kind, accessibilityIdentifier: String, action: (() -> Void)? = nil) {
        self.kind = kind
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        face
            .accessibilityIdentifier(accessibilityIdentifier)
    }

    @ViewBuilder private var face: some View {
        if let action {
            Button(action: action) { DSChipFace(kind: kind) }
                .buttonStyle(DSFlatButtonStyle())
        } else {
            DSChipFace(kind: kind)
        }
    }
}

extension DSChip.Kind {
    /// The words a screen reader speaks for the whole chip.
    var accessibilityLabel: String {
        switch self {
        case let .time(time, date, weekday): [date, weekday, time].compactMap { $0 }.joined(separator: " ")
        case let .date(text), let .option(text, _), let .header(text): text
        }
    }

    var isSelected: Bool {
        guard case let .option(_, isSelected) = self else { return false }
        return isSelected
    }
}

private struct DSChipFace: View {
    let kind: DSChip.Kind
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        content
            .frame(minHeight: minHeight, maxHeight: maxHeight)
            .dsSurface(surface)
            .contentShape(contentShape)
            .opacity(isEnabled ? 1 : DSOpacity.disabled)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind.accessibilityLabel)
            .accessibilityAddTraits(kind.isSelected ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case let .time(time, date, weekday):
            HStack(spacing: DSSpacing.space4) {
                if let date { Text(date).dsText(.body) }
                if let weekday { Text(weekday).dsText(.caption) }
                Text(time).dsText(.bodySmall)
            }
            .padding(.horizontal, DSSpacing.space8)
        case let .date(text), let .header(text):
            Text(text).dsText(.bodySmall).padding(.horizontal, DSSpacing.space8)
        case let .option(text, isSelected):
            Text(text)
                .dsText(.body, ink: isSelected ? .onPrimary : .secondary)
                .padding(.horizontal, DSSpacing.space20)
                .frame(minWidth: DSComponentWidth.optionChipMin)
        }
    }

    private var minHeight: CGFloat {
        switch kind {
        case .time, .date, .header: DSControlHeight.chip
        case .option: DSControlHeight.field
        }
    }

    /// The capsule chips are exactly 24 tall, as Figma draws them: the date's `body` line is
    /// taller, and its glyphs overflow the node unclipped. The option chip grows with its text.
    private var maxHeight: CGFloat? {
        switch kind {
        case .time, .date, .header: DSControlHeight.chip
        case .option: nil
        }
    }

    private var surface: DSSurface {
        switch kind {
        case .time, .date, .header: .capsule(fill: DSColor.fillMuted, feltWidth: DSFeltWidth.card)
        case let .option(_, isSelected): .optionChip(isSelected: isSelected)
        }
    }

    private var contentShape: AnyShape {
        switch kind {
        case .time, .date, .header: AnyShape(Capsule())
        case .option: AnyShape(RoundedRectangle(cornerRadius: DSRadius.control))
        }
    }
}

/// Spec §6.3: 25 tall, radius 8, padding 4 and 6, `fill.tag`, `caption.tag` in `ink.heading` (D-33).
struct DSTag: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .dsText(.captionTag)
            .padding(.vertical, DSSpacing.space4)
            .padding(.horizontal, DSSpacing.space6)
            .dsSurface(.tag)
    }
}

#if DEBUG
#Preview("DSChip") {
    ScrollView { DSCatalogSheet(component: .chip) }
}

#Preview("DSTag") {
    ScrollView { DSCatalogSheet(component: .tag) }
}
#endif
