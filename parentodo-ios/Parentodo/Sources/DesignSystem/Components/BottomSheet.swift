import SwiftUI

// MARK: - DSBottomSheet
//
// Phase 10b compound component. JSON spec: design-systems/parentodo-v10a/components/bottom-sheet.json.
//
// Plan §585 ScheduleEditSheet uses this for the 3-step navigation sheet:
// caller wraps each step in a DSBottomSheet and lets SwiftUI's
// `.sheet(...)` + `.presentationDetents([...])` handle modality.
//
// Detents:
//   .medium — typical "form" detent  (~50% screen height)
//   .large  — fuller detent for content-heavy steps (~90%)
//
// Slots:
//   header     — required; styled with heading.sm + content.primary
//   content    — main body; flexes; padded with screen.margin.md
//   footer     — optional action row (DSButtons); fixed at bottom
//   navigation — optional stepper / breadcrumb chip row above footer;
//                gap.sm spacing.
//
public struct DSBottomSheet<
    Header: View,
    Content: View,
    Navigation: View,
    Footer: View
>: View {
    public enum Detent: Sendable { case medium, large }

    public let detent: Detent
    private let header: Header
    private let content: Content
    private let navigation: Navigation
    private let footer: Footer

    public init(
        detent: Detent = .medium,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder navigation: () -> Navigation = { EmptyView() },
        @ViewBuilder footer: () -> Footer = { EmptyView() }
    ) {
        self.detent = detent
        self.header = header()
        self.content = content()
        self.navigation = navigation()
        self.footer = footer()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .font(DSFont.headingSm.swiftUIFont)
                .foregroundColor(DSColor.contentPrimaryDefaultColor)
                .padding(.horizontal, DSSpacing.screenMarginMd)
                .padding(.vertical, DSSpacing.componentPaddingYLg)

            VStack(alignment: .leading, spacing: DSSpacing.gapLg) {
                content
            }
            .padding(.horizontal, DSSpacing.screenMarginMd)
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                navigation
            }
            .padding(.horizontal, DSSpacing.screenMarginMd)

            VStack(alignment: .leading, spacing: DSSpacing.gapMd) {
                footer
            }
            .padding(.horizontal, DSSpacing.screenMarginMd)
            .padding(.vertical, DSSpacing.componentPaddingYLg)
        }
        .background(DSColor.surfaceElevatedDefaultColor)
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: DSRadius.surfaceLg,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: DSRadius.surfaceLg,
                style: .continuous
            )
        )
    }

    /// Helper to translate the design-system detent to SwiftUI's PresentationDetent.
    /// Use as `.presentationDetents([sheet.detent.swiftUIDetent])` on the caller's
    /// `.sheet(...)` modifier.
    public var swiftUIDetent: PresentationDetent {
        switch detent {
        case .medium: return .medium
        case .large: return .large
        }
    }
}

public extension DSBottomSheet.Detent {
    var swiftUIDetent: PresentationDetent {
        switch self {
        case .medium: return .medium
        case .large: return .large
        }
    }
}
