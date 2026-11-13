import SwiftUI

struct ScheduleEditStepScaffold<Content: View, Actions: View>: View {
    let title: String
    let exitTitle: String
    let onExit: () -> Void
    let errorMessage: String?
    let content: Content
    let actions: Actions

    init(
        title: String,
        exitTitle: String,
        onExit: @escaping () -> Void,
        errorMessage: String? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.exitTitle = exitTitle
        self.onExit = onExit
        self.errorMessage = errorMessage
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScheduleEditHeader(title: title, exitTitle: exitTitle, onExit: onExit)
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ScheduleEditLayout.contentSpacing)
                    .padding(.top, DSSpacing.gapMd)
                    .padding(.bottom, DSSpacing.gapLg)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            ScheduleEditActionBar(errorMessage: errorMessage) { actions }
        }
    }
}

struct ScheduleEditHeader: View {
    let title: String
    let exitTitle: String
    let onExit: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: DSSpacing.gapMd) {
            Text(title)
                .parentodoFont(18, weight: .bold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button(action: onExit) {
                Text(exitTitle)
                    .parentodoFont(17, weight: .medium)
                    .frame(
                        minWidth: ScheduleEditLayout.minimumHitSize,
                        minHeight: ScheduleEditLayout.minimumHitSize
                    )
            }
            .foregroundColor(.accentColor)
            .accessibilityIdentifier("schedule-edit-dismiss")
        }
        .padding(.horizontal, ScheduleEditLayout.contentSpacing)
        .padding(.top, DSSpacing.componentPaddingYSm)
        .padding(.bottom, DSSpacing.gapSm)
    }
}

struct ScheduleEditActionBar<Actions: View>: View {
    let errorMessage: String?
    let actions: Actions

    init(errorMessage: String?, @ViewBuilder actions: () -> Actions) {
        self.errorMessage = errorMessage
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: DSSpacing.gapSm) {
            ScheduleEditErrorText(message: errorMessage)
            actions
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, ScheduleEditLayout.contentSpacing)
        .padding(.top, DSSpacing.componentPaddingYSm)
        .padding(.bottom, DSSpacing.gapSm)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
