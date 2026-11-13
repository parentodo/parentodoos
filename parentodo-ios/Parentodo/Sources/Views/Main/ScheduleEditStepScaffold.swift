import SwiftUI

struct ScheduleEditStepScaffold<Content: View>: View {
    let title: String
    let exitTitle: String
    let confirmTitle: String
    let confirmDisabled: Bool
    let errorMessage: String?
    let onExit: () -> Void
    let onConfirm: () -> Void
    let content: Content

    init(
        title: String,
        exitTitle: String,
        confirmTitle: String,
        confirmDisabled: Bool,
        errorMessage: String? = nil,
        onExit: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.exitTitle = exitTitle
        self.confirmTitle = confirmTitle
        self.confirmDisabled = confirmDisabled
        self.errorMessage = errorMessage
        self.onExit = onExit
        self.onConfirm = onConfirm
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScheduleEditHeader(title: title)
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DSSpacing.screenMarginFrame)
                    .padding(.top, DSSpacing.gapMd)
                    .padding(.bottom, DSSpacing.gapLg)
            }
            .scrollBounceBehavior(.basedOnSize)
            ScheduleEditActionBar(
                errorMessage: errorMessage,
                exitTitle: exitTitle,
                confirmTitle: confirmTitle,
                confirmDisabled: confirmDisabled,
                onExit: onExit,
                onConfirm: onConfirm
            )
        }
        .background(Color.onboardingSurface)
    }
}

struct ScheduleEditHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(DSFont.headingSm.swiftUIFont)
            .foregroundColor(DSColor.contentPrimaryDefaultColor)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DSSpacing.screenMarginFrame)
            .padding(.top, DSSpacing.componentPaddingYSm)
            .padding(.bottom, DSSpacing.gapSm)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ScheduleEditActionBar: View {
    let errorMessage: String?
    let exitTitle: String
    let confirmTitle: String
    let confirmDisabled: Bool
    let onExit: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(spacing: DSSpacing.gapSm) {
            ScheduleEditErrorText(message: errorMessage)
                .padding(.horizontal, DSSpacing.screenMarginFrame)
            DualBottomButtons(
                backTitle: exitTitle,
                nextTitle: confirmTitle,
                backIdentifier: "schedule-edit-dismiss",
                nextIdentifier: "schedule-edit-confirm",
                nextDisabled: confirmDisabled,
                onBack: onExit,
                onNext: onConfirm
            )
        }
        .padding(.top, DSSpacing.componentPaddingYSm)
        .background(Color.onboardingSurface)
        .overlay(alignment: .top) { Divider() }
    }
}
