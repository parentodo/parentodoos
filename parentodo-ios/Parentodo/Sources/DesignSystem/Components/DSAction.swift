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

/// What a dialog button or a bottom-bar button means. Each role is one `DSButton` variant, so a
/// screen picks a meaning and never a color.
enum DSActionRole: CaseIterable, Sendable {
    /// `fill.primary` with `ink.onPrimary`.
    case primary
    /// `fill.muted` with `ink.heading`: a back button, a second choice.
    case secondary
    /// 「いいえ」: `fill.muted` with `ink.secondary`.
    case cancel
    /// `fill.muted` with `ink.accent` (D-07).
    case destructive

    var variant: DSButton.Variant {
        switch self {
        case .primary: .pink
        case .secondary: .greyHeading
        case .cancel: .greyQuiet
        case .destructive: .greyAccent
        }
    }
}

/// Whether a dialog or bar button can be pressed. A disabled button draws D-25, and its
/// `reason` is what VoiceOver says about why.
enum DSActionAvailability: Equatable, Sendable {
    case enabled
    case disabled(reason: String? = nil)

    var isEnabled: Bool { self == .enabled }

    var accessibilityHint: String {
        guard case let .disabled(reason) = self else { return "" }
        return reason ?? ""
    }
}

/// An action and its role: one button of a dialog or of a bottom bar.
struct DSRoleAction {
    let role: DSActionRole
    let action: DSAction
    let availability: DSActionAvailability

    init(_ role: DSActionRole, _ action: DSAction, availability: DSActionAvailability = .enabled) {
        self.role = role
        self.action = action
        self.availability = availability
    }
}

extension DSRoleAction {
    /// This action as its full-width `DSButton`: dialogs and bars draw their buttons through this.
    @MainActor var button: some View {
        DSButton(
            action.title, variant: role.variant, width: .fill,
            accessibilityIdentifier: action.accessibilityIdentifier
        ) { action.perform() }
        .disabled(!availability.isEnabled)
        .accessibilityHint(availability.accessibilityHint)
    }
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
