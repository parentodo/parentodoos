import SwiftUI

// Spec §6.9. 52 tall, fills the proposed width, cells of equal width. Selection is a binding.
// Selected cell: `fill.primary` with `ink.onPrimary` (D-30). Others: `ink.secondary` (D-08).
// Disabled comes from `.disabled(_:)` and dims the whole control to `DSOpacity.disabled`.
//
//   DSSegmentedControl(selection: $period, segments: [
//       DSSegment(.week, title: "週", accessibilityIdentifier: "status-period-week"),
//       DSSegment(.month, title: "月", accessibilityIdentifier: "status-period-month")
//   ])

struct DSSegment<Value: Hashable> {
    let value: Value
    let title: String
    let accessibilityIdentifier: String

    init(_ value: Value, title: String, accessibilityIdentifier: String) {
        self.value = value
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
    }
}

struct DSSegmentedControl<Value: Hashable>: View {
    @Binding private var selection: Value
    private let segments: [DSSegment<Value>]
    @Environment(\.isEnabled) private var isEnabled

    init(selection: Binding<Value>, segments: [DSSegment<Value>]) {
        _selection = selection
        self.segments = segments
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                cell(segment, index: index)
            }
        }
        .frame(minHeight: DSControlHeight.field)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(isEnabled ? 1 : DSOpacity.disabled)
    }

    private func cell(_ segment: DSSegment<Value>, index: Int) -> some View {
        let isSelected = segment.value == selection
        return Button { selection = segment.value } label: {
            Text(segment.title)
                .dsText(.body, ink: isSelected ? .onPrimary : .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .dsSurface(.segmentCell(index: index, count: segments.count, isSelected: isSelected))
                .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(segment.accessibilityIdentifier)
    }
}

#if DEBUG
#Preview("DSSegmentedControl") {
    ScrollView { DSCatalogSheet(component: .segmentedControl) }
}
#endif
