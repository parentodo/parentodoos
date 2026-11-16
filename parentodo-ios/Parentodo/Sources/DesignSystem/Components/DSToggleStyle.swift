import SwiftUI

// Spec §6.15. The system `Toggle` keeps isOn, VoiceOver semantics and the identifier, and DS
// supplies only the look. The label is never drawn: a row shows its own title, and the label
// is what VoiceOver speaks.
//
//   Toggle("期間表示", isOn: $showsPeriod).toggleStyle(.dsSwitch).labelsHidden()
//       .accessibilityIdentifier("setting-period-display-toggle")
//   Toggle(todo.title, isOn: selectionBinding(todo)).toggleStyle(.dsCheck).labelsHidden()
//       .accessibilityIdentifier("todo-row-select-\(todo.id)")
//
// Off, on and disabled are the toggle's `isOn` and the environment's `isEnabled`. The 24pt
// tracks are tappable from a 44pt square around them.

struct DSToggleStyle: ToggleStyle {
    enum Kind: CaseIterable, Sendable {
        /// 48x24 track with an 18pt knob, 4pt inset.
        case toggle
        /// 24pt circle with a check.
        case check
    }

    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { face(isOn: configuration.isOn) }
            .buttonStyle(DSFlatButtonStyle())
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }

    @ViewBuilder private func face(isOn: Bool) -> some View {
        switch kind {
        case .toggle: DSSwitchFace(isOn: isOn, isEnabled: isEnabled)
        case .check: DSCheckGlyph(isOn: isOn, isEnabled: isEnabled)
        }
    }
}

extension ToggleStyle where Self == DSToggleStyle {
    static var dsSwitch: DSToggleStyle { DSToggleStyle(kind: .toggle) }
    static var dsCheck: DSToggleStyle { DSToggleStyle(kind: .check) }
}

private struct DSSwitchFace: View {
    let isOn: Bool
    let isEnabled: Bool

    var body: some View {
        Circle()
            .fill(DSColor.surfacePage)
            .frame(width: DSComponentWidth.toggleKnob, height: DSComponentWidth.toggleKnob)
            .padding(.horizontal, DSSpacing.space4)
            .frame(
                width: DSComponentWidth.toggleTrack, height: DSControlHeight.toggle,
                alignment: isOn ? .trailing : .leading
            )
            .dsSurface(.toggleTrack(isOn: isOn, isEnabled: isEnabled))
            .animation(.snappy, value: isOn)
            .contentShape(Rectangle().inset(by: -DSSpacing.space10))
    }
}

/// The 24pt check circle of §6.15. On: `fill.primary` with a white check. Off: a
/// `stroke.checkOff` ring with no check. Disabled on: `fill.controlDisabled` with the white
/// check. Disabled off: the off ring at `DSOpacity.disabled`, so a disabled control never
/// shows a check it does not have.
struct DSCheckGlyph: View {
    let isOn: Bool
    let isEnabled: Bool
    /// 24 for the control and the member-card badge, 15 for the content-card strip (§6.7). The
    /// mark stroke and the white ring scale with it.
    var diameter: CGFloat = DSControlHeight.check

    private var scale: CGFloat { diameter / DSControlHeight.check }

    var body: some View {
        DSCheckMark()
            .stroke(
                DSColor.strokePhoto,
                style: StrokeStyle(lineWidth: DSLineWidth.cross * scale, lineCap: .round, lineJoin: .round)
            )
            .opacity(isOn ? 1 : 0)
            .frame(width: diameter, height: diameter)
            .dsSurface(.checkCircle(isOn: isOn, isEnabled: isOn ? isEnabled : true, ring: DSFeltWidth.avatar * scale))
            .opacity(isEnabled ? 1 : (isOn ? 1 : DSOpacity.disabled))
            .contentShape(Rectangle().inset(by: -DSSpacing.space10))
    }
}

private struct DSCheckMark: Shape {
    private static let start = CGPoint(x: 0.3, y: 0.52)
    private static let corner = CGPoint(x: 0.44, y: 0.66)
    private static let end = CGPoint(x: 0.7, y: 0.36)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, point) in [Self.start, Self.corner, Self.end].enumerated() {
            let mapped = CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
            if index == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        return path
    }
}
