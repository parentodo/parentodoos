import SwiftUI

// MARK: - DSModal
//
// Phase 10b compound component. JSON spec: design-systems/parentodo-v10a/components/modal.json.
//
// Layout: a styled container with header / content / footer slots; the caller
// presents it via SwiftUI's `.sheet(...)` modifier and chooses centered vs
// fullscreen by passing the matching `.presentationDetents` set on the parent
// `.sheet`. This component owns the *appearance*, not the presentation.
//
// Variants:
//   .centered   — used by Plan §575 NewEditView Cancel/Save modal
//   .fullscreen — full-bleed dialog, e.g. settings detail
//
// Slots (closures so the caller composes any SwiftUI view):
//   header  — optional title row; styled with heading.md + content.primary
//   content — main body; gap.md spacing between children when stacked
//   footer  — optional action row (typically two DSButtons)
//
// Elevation slot from modal.json (`elevation.surface.modal`) is omitted —
// Phase 9 iOS export does not emit elevation tokens (Variables unsupported).
//
public struct DSModal<Header: View, Content: View, Footer: View>: View {
    public enum Layout: Sendable { case centered, fullscreen }

    public let layout: Layout
    private let header: Header
    private let content: Content
    private let footer: Footer

    public init(
        layout: Layout = .centered,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.layout = layout
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapMd) {
            header
                .font(DSFont.headingMd.swiftUIFont)
                .foregroundColor(DSColor.contentPrimaryDefaultColor)

            content

            Spacer(minLength: 0)

            footer
                .padding(.vertical, DSSpacing.componentPaddingYMd)
        }
        .padding(.horizontal, DSSpacing.screenMarginMd)
        .padding(.vertical, DSSpacing.componentPaddingYLg)
        .frame(
            maxWidth: layout == .fullscreen ? .infinity : nil,
            maxHeight: layout == .fullscreen ? .infinity : nil
        )
        .background(
            RoundedRectangle(cornerRadius: DSRadius.surfaceMd, style: .continuous)
                .fill(DSColor.surfaceElevatedDefaultColor)
        )
    }
}

// Convenience: header-only or footer-only initializers when not all slots are
// needed. SwiftUI's @ViewBuilder treats EmptyView as zero-cost.
public extension DSModal where Header == EmptyView {
    init(
        layout: Layout = .centered,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(layout: layout, header: { EmptyView() }, content: content, footer: footer)
    }
}

public extension DSModal where Footer == EmptyView {
    init(
        layout: Layout = .centered,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) {
        self.init(layout: layout, header: header, content: content, footer: { EmptyView() })
    }
}

public extension DSModal where Header == EmptyView, Footer == EmptyView {
    init(
        layout: Layout = .centered,
        @ViewBuilder content: () -> Content
    ) {
        self.init(layout: layout, header: { EmptyView() }, content: content, footer: { EmptyView() })
    }
}
