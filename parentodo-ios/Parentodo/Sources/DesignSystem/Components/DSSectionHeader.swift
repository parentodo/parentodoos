import SwiftUI

// Spec §6.4. Every right-side control of the three header rows is a case of `Accessory`, so
// the render matrix enumerates them and a screen cannot invent another.
//
//   DSSectionHeader("今日", detail: "11/15", style: .card,
//       accessory: .add(DSAction("追加", accessibilityIdentifier: "home-add-today") { add() }))
//   DSSectionHeader("リスケ", detail: "3", style: .reschedule,
//       accessory: .disclosure(isExpanded: isOpen, DSAction("リスケ", accessibilityIdentifier: "home-reschedule") { ... }))
//   DSSectionHeader("家族", style: .setting,
//       accessory: .add(DSAction("家族を追加", accessibilityIdentifier: "setting-family-add") { ... }))

struct DSSectionHeader: View {
    enum Style: CaseIterable, Sendable {
        /// Main card header, 26 tall. Title `body.small` in `ink.body`, detail in `ink.secondary`.
        case card
        /// Reschedule header, 26 tall. The detail is a count in `body`.
        case reschedule
        /// Settings section, 48 tall. Title `body.small` in `ink.heading`.
        case setting

        var height: CGFloat {
            self == .setting ? DSControlHeight.sectionHeaderSetting : DSControlHeight.sectionHeaderCard
        }

        var titleInk: DSInk { self == .setting ? .heading : .body }
        var detailRole: DSTextRole { self == .reschedule ? .body : .bodySmall }
    }

    enum Accessory {
        /// 18pt add circle with a white cross: `fill.primary`, or `fill.primarySoft` in settings.
        case add(DSAction)
        /// 32x32 grey icon button.
        case order(Image, DSAction)
        /// S pink capsule.
        case save(DSAction)
        /// 20x20 triangle.
        case disclosure(isExpanded: Bool, DSAction)
    }

    private let title: String
    private let detail: String?
    private let style: Style
    private let accessory: Accessory?

    init(_ title: String, detail: String? = nil, style: Style, accessory: Accessory? = nil) {
        self.title = title
        self.detail = detail
        self.style = style
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            Text(title)
                .dsText(.bodySmall, ink: style.titleInk)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).dsText(style.detailRole, ink: .secondary)
            }
            Spacer(minLength: DSSpacing.space8)
            accessoryView
        }
        .frame(minHeight: style.height)
    }

    @ViewBuilder private var accessoryView: some View {
        switch accessory {
        case let .add(action):
            DSAddButton(action: action, soft: style == .setting)
        case let .order(icon, action):
            DSButton(
                icon: icon, accessibilityLabel: action.title, variant: .grey, size: .small,
                accessibilityIdentifier: action.accessibilityIdentifier
            ) { action.perform() }
        case let .save(action):
            DSButton(action.title, size: .small, accessibilityIdentifier: action.accessibilityIdentifier) {
                action.perform()
            }
        case let .disclosure(isExpanded, action):
            Button(action: action.perform) {
                DSDisclosureGlyph(isExpanded: isExpanded)
                    .contentShape(Rectangle().inset(by: -DSSpacing.space8))
            }
            .buttonStyle(DSFlatButtonStyle())
            .accessibilityLabel(action.title)
            .accessibilityIdentifier(action.accessibilityIdentifier)
        case nil:
            EmptyView()
        }
    }
}

/// The 18pt add circle. Its tap target reaches 10pt past the circle, so the row stays 26 tall.
private struct DSAddButton: View {
    let action: DSAction
    let soft: Bool

    var body: some View {
        Button(action: action.perform) {
            DSCrossShape()
                .stroke(
                    DSColor.strokePhoto,
                    style: StrokeStyle(lineWidth: DSLineWidth.cross, lineCap: .round)
                )
                .frame(width: DSGlyphSize.addCross, height: DSGlyphSize.addCross)
                .frame(width: DSControlHeight.addIcon, height: DSControlHeight.addIcon)
                .dsSurface(.addCircle(soft: soft))
                .contentShape(Rectangle().inset(by: -DSSpacing.space10))
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(action.accessibilityIdentifier)
    }
}

private struct DSCrossShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

#if DEBUG
#Preview("DSSectionHeader") {
    ScrollView { DSCatalogSheet(component: .sectionHeader) }
}
#endif
