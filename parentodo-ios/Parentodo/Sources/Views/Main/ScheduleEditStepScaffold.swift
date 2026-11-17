import SwiftUI

/// The sheet height a step needs to show all of its content without scrolling.
struct ScheduleEditFittedHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ScheduleEditStepScaffold<Content: View>: View {
    let title: String
    let actions: [DSRoleAction]
    let errorMessage: String?
    let content: Content

    @State private var sheetHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    init(
        title: String,
        actions: [DSRoleAction],
        errorMessage: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.actions = actions
        self.errorMessage = errorMessage
        self.content = content()
    }

    var body: some View {
        DSBottomSheet(actions: actions) {
            VStack(alignment: .leading, spacing: 0) {
                ScheduleEditHeader(title: title)
                ScrollView {
                    VStack(spacing: DSSpacing.space16) {
                        content
                        ScheduleEditErrorText(message: errorMessage)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.top, DSSpacing.space12)
                    .padding(.bottom, DSSpacing.space16)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { contentHeight = $0 })
                }
                .scrollBounceBehavior(.basedOnSize)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { viewportHeight = $0 })
            }
        }
        .background {
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { sheetHeight = $0 })
        }
        .preference(key: ScheduleEditFittedHeightKey.self, value: fittedHeight)
    }

    /// Everything around the scroll view stays, and the scroll view gets exactly its content.
    /// The sum does not depend on the current height, so resizing to it converges in one pass.
    private var fittedHeight: CGFloat {
        guard sheetHeight > 0, viewportHeight > 0, contentHeight > 0 else { return 0 }
        return (sheetHeight - viewportHeight + contentHeight).rounded(.up)
    }
}

struct ScheduleEditHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .dsText(.titleSection, ink: .heading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space24)
            .padding(.bottom, DSSpacing.space8)
            .accessibilityAddTraits(.isHeader)
    }
}
