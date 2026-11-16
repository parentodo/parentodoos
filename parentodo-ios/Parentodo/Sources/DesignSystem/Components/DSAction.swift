import SwiftUI

/// One tappable thing a composite component renders: a dialog button, a toast action, an
/// empty-state button, a header chip. `title` is the visible label, or the accessibility label
/// when the component shows only an icon. The identifier is required because UI tests select
/// by it (`setting-*`, `tab-*`, `todo-completion-undo-*`).
struct DSAction {
    let title: String
    let accessibilityIdentifier: String
    let perform: @MainActor () -> Void

    init(_ title: String, accessibilityIdentifier: String, perform: @escaping @MainActor () -> Void) {
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
        self.perform = perform
    }
}

/// An icon-only action. VoiceOver speaks `action.title`.
struct DSIconAction {
    let icon: Image
    let action: DSAction
}

/// Visual interaction state of a pressable control. Palettes take it as plain input, so a
/// specimen can draw `.pressed` without a finger.
enum DSControlState: CaseIterable, Sendable {
    case normal, pressed, disabled

    /// Disabled wins over pressed.
    init(isEnabled: Bool, isPressed: Bool) {
        guard isEnabled else {
            self = .disabled
            return
        }
        self = isPressed ? .pressed : .normal
    }
}

/// Draws the label as is. A pressable control that owns its pixels (chip, segment cell, toggle)
/// uses it instead of `.plain`, so the system adds no press or disabled dimming of its own.
struct DSFlatButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
