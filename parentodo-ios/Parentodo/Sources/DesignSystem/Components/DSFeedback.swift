import SwiftUI

// Spec §6.17 empty state and §6.18 toast. Neither owns a timer or presentation state: the
// caller decides when each exists. The toast posts the VoiceOver announcement when it appears.
//
//   DSEmptyState(title: "やることはありません", message: "ガイドから追加できます",
//       action: DSAction("ガイドを見る", accessibilityIdentifier: "home-empty-guides") { ... })
//
//   content.dsToast(undoPrompt.map { prompt in
//       DSToast(message: "「\(prompt.todoTitle)」を完了しました",
//           action: DSAction("元に戻す", accessibilityIdentifier: "todo-completion-undo-button") { ... },
//           dismiss: DSAction("閉じる", accessibilityIdentifier: "todo-completion-undo-dismiss") { ... })
//   })

/// Centred, 36 below the header: title, message 12 below, and one L pink capsule 24 below that.
/// Never `ContentUnavailableView`.
struct DSEmptyState: View {
    private let title: String
    private let message: String?
    private let action: DSAction?

    init(title: String, message: String? = nil, action: DSAction? = nil) {
        self.title = title
        self.message = message
        self.action = action
    }

    var body: some View {
        VStack(spacing: DSSpacing.space24) {
            VStack(spacing: DSSpacing.space12) {
                Text(title).dsText(.titleSection, ink: .body).accessibilityAddTraits(.isHeader)
                if let message { Text(message).dsText(.body, ink: .secondary) }
            }
            .multilineTextAlignment(.center)
            if let action {
                DSButton(action.title, accessibilityIdentifier: action.accessibilityIdentifier) { action.perform() }
            }
        }
        .padding(.top, DSSpacing.space36)
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// The section-card surface with a message, one S light-pink action and an optional close.
struct DSToast: View {
    private let message: String
    private let action: DSAction
    private let dismiss: DSAction?

    init(message: String, action: DSAction, dismiss: DSAction? = nil) {
        self.message = message
        self.action = action
        self.dismiss = dismiss
    }

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            Text(message)
                .dsText(.bodySmall)
                .frame(maxWidth: .infinity, alignment: .leading)
            DSButton(
                action.title, variant: .pinkLight, size: .small,
                accessibilityIdentifier: action.accessibilityIdentifier
            ) { action.perform() }
            if let dismiss {
                Button { dismiss.perform() } label: {
                    Image(systemName: "xmark")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: DSGlyphSize.small, height: DSGlyphSize.small)
                        .foregroundStyle(DSInk.secondary.color)
                        .frame(width: DSControlHeight.iconCell, height: DSControlHeight.iconCell)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSFlatButtonStyle())
                .accessibilityLabel(dismiss.title)
                .accessibilityIdentifier(dismiss.accessibilityIdentifier)
            }
        }
        .padding(.vertical, DSSpacing.space12)
        .padding(.horizontal, DSSpacing.space16)
        .dsSurface(.sectionCard)
        .onAppear { AccessibilityNotification.Announcement(message).post() }
    }
}

extension View {
    /// Pins `toast` 12 above the bottom safe area, which includes the tab bar's strip.
    func dsToast(_ toast: DSToast?) -> some View {
        overlay(alignment: .bottom) {
            if let toast {
                toast
                    .padding(.horizontal, DSSpacing.space24)
                    .padding(.bottom, DSSpacing.space12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut, value: toast != nil)
    }
}

#if DEBUG
#Preview("DSEmptyState") {
    ScrollView { DSCatalogSheet(component: .emptyState) }
}

#Preview("DSToast") {
    ScrollView { DSCatalogSheet(component: .toast) }
}
#endif
