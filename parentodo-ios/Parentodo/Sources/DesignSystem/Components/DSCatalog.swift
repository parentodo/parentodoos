#if DEBUG
import SwiftUI

// One list of rendered states per component, built from the components' `CaseIterable` enums.
// Previews and the render tests read the same list, so:
// - a new case in `DSButton.Variant`, `DSControlState` or `DSTextRole` adds specimens with no
//   test edit;
// - a new `Component` case does not compile until `specimens(for:)` handles it;
// - a new `struct DS...: View` that no specimen draws fails `scripts/verify/check-ds-catalog.sh`.
// Debug only: the catalog exists for previews and tests.

/// One rendered state of one component.
struct DSSpecimen: Identifiable, Sendable, CustomStringConvertible {
    enum Rendering: Sendable {
        /// The component a screen uses, state driven by the environment.
        case live
        /// The component's face with a forced state (pressed cannot be triggered offscreen).
        case face
    }

    let component: DSCatalog.Component
    /// Unique within the component. Also the exported PNG's file name.
    let name: String
    /// The spec node size on the axes the spec fixes. The render test asserts the laid-out size.
    let node: DSNodeSize
    let rendering: Rendering
    let make: @MainActor @Sendable () -> AnyView

    var id: String { "\(component.rawValue)/\(name)" }
    var description: String { id }
}

struct DSNodeSize: Equatable, Sendable {
    let width: CGFloat?
    let height: CGFloat?

    static let free = Self(width: nil, height: nil)
    static func height(_ value: CGFloat) -> Self { Self(width: nil, height: value) }
    static func square(_ side: CGFloat) -> Self { Self(width: side, height: side) }
    static func size(width: CGFloat, height: CGFloat) -> Self { Self(width: width, height: height) }
}

enum DSCatalog {
    enum Component: String, CaseIterable, Sendable {
        case text, button, chip, tag, segmentedControl, toggle, textField
        case card, listRow, sectionHeader, avatar, glyph
        case navigationHeader, tabBar, bottomSheet, actionBar, modal, emptyState, toast
    }

    static var all: [DSSpecimen] { Component.allCases.flatMap { specimens(for: $0) } }

    static func specimens(for component: Component) -> [DSSpecimen] {
        switch component {
        case .text: textSpecimens
        case .button: buttonPaintSpecimens + buttonMetricSpecimens + [buttonFillSpecimen]
        case .chip: chipSpecimens
        case .tag: tagSpecimens
        case .segmentedControl: segmentedControlSpecimens
        case .toggle: toggleSpecimens
        case .textField: textFieldSpecimens
        case .card: cardSpecimens
        case .listRow: listRowSpecimens
        case .sectionHeader: sectionHeaderSpecimens
        case .avatar: avatarSpecimens
        case .glyph: glyphSpecimens
        case .navigationHeader: navigationHeaderSpecimens
        case .tabBar: tabBarSpecimens
        case .bottomSheet: bottomSheetSpecimens
        case .actionBar: actionBarSpecimens
        case .modal: modalSpecimens
        case .emptyState: emptyStateSpecimens
        case .toast: toastSpecimens
        }
    }

    static func specimen<V: View>(
        _ component: Component,
        _ name: String,
        node: DSNodeSize,
        rendering: DSSpecimen.Rendering = .live,
        @ViewBuilder _ make: @escaping @MainActor @Sendable () -> V
    ) -> DSSpecimen {
        DSSpecimen(component: component, name: name, node: node, rendering: rendering) { AnyView(make()) }
    }
}

// MARK: - Text

private extension DSCatalog {
    /// Every role on one line, where the layout height is the Figma line height, and wrapped.
    static var textSpecimens: [DSSpecimen] {
        DSTextRole.allCases.flatMap { role in
            [
                specimen(.text, "\(role).oneLine", node: .height(role.config.size * role.config.lineHeight)) {
                    Text("やること").dsText(role)
                },
                specimen(.text, "\(role).twoLines", node: .free) {
                    Text("やること\nリスト").dsText(role)
                }
            ]
        }
    }
}

// MARK: - Button

private extension DSCatalog {
    enum ButtonContent: CaseIterable {
        case text, icon, iconText

        var content: DSButton.Content {
            switch self {
            case .text: .text("保存")
            case .icon: .icon(Image(systemName: "calendar"), accessibilityLabel: "日付")
            case .iconText: .iconText(Image(systemName: "plus"), "追加")
            }
        }
    }

    // Two exhaustive axes, not the full product: colors depend on (variant, state) only and
    // metrics on (size, content) only.

    /// Normal and disabled draw the real `DSButton`, disabled through `.disabled(true)`, which
    /// is the path D-25 is about.
    static var buttonPaintSpecimens: [DSSpecimen] {
        DSButton.Variant.allCases.flatMap { variant in
            DSControlState.allCases.map { state in
                let node = DSNodeSize.height(DSButton.Size.large.metrics.height)
                guard state != .pressed else {
                    return specimen(.button, "\(variant).\(state)", node: node, rendering: .face) {
                        DSButtonFace(content: .text("ボタン"), variant: variant, size: .large, width: .hug, state: state)
                    }
                }
                return specimen(.button, "\(variant).\(state)", node: node) {
                    DSButton("ボタン", variant: variant, accessibilityIdentifier: "specimen-\(variant)-\(state)") {}
                        .disabled(state == .disabled)
                }
            }
        }
    }

    static var buttonMetricSpecimens: [DSSpecimen] {
        DSButton.Size.allCases.flatMap { size in
            ButtonContent.allCases.map { kind in
                let height = size.metrics.height
                return specimen(
                    .button, "\(size).\(kind)", node: kind == .icon ? .square(height) : .height(height),
                    rendering: .face
                ) {
                    DSButtonFace(content: kind.content, variant: .pink, size: size, width: .hug, state: .normal)
                }
            }
        }
    }

    /// `.fill` in a container of the spec's page content width.
    static var buttonFillSpecimen: DSSpecimen {
        let node = DSNodeSize.size(width: DSComponentWidth.pageContent, height: DSButton.Size.large.metrics.height)
        return specimen(.button, "large.fill", node: node) {
            DSButton("はじめる", width: .fill, accessibilityIdentifier: "specimen-fill") {}
                .frame(width: DSComponentWidth.pageContent)
        }
    }
}

/// Every specimen of one component in a labelled column. `#Preview` and the contact-sheet
/// render test both draw it.
struct DSCatalogSheet: View {
    let component: DSCatalog.Component

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space12) {
            ForEach(DSCatalog.specimens(for: component)) { specimen in
                Text(specimen.name).dsText(.caption, ink: .secondary)
                specimen.make()
            }
        }
        .padding(DSSpacing.space24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurface(.page)
    }
}

#Preview("DSText") {
    ScrollView { DSCatalogSheet(component: .text) }
}
#endif
