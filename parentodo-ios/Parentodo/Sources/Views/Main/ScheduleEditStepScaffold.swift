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
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.top, DSSpacing.space12)
                    .padding(.bottom, DSSpacing.space16)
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
        .background(DSColor.surfacePage)
    }
}

struct ScheduleEditHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.zenMaru(DSFont.titleSection))
            .foregroundColor(DSColor.contentPrimaryDefaultColor)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space8)
            .padding(.bottom, DSSpacing.space8)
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
        VStack(spacing: DSSpacing.space8) {
            ScheduleEditErrorText(message: errorMessage)
                .padding(.horizontal, DSSpacing.space24)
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
        .padding(.top, DSSpacing.space8)
        .background(DSColor.surfacePage)
        .overlay(alignment: .top) { Divider() }
    }
}
