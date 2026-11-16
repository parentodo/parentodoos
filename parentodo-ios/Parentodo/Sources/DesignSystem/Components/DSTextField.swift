import SwiftUI

// Spec §6.16, D-34. A text input row with a label above, a placeholder, or both. Text and
// focus-independent state come in as parameters; the caller passes the identifier.
//
//   DSTextField(.titled("お名前", placeholder: "ハル"), text: $name,
//               accessibilityIdentifier: "onboarding-parent-name")
//   DSTextField(.placeholder("メモ"), text: $memo, lines: .multiple, accessibilityIdentifier: "new-edit-memo")
//   DSTextField(.titled("メール"), text: $email, validation: isValid ? .valid : .invalid,
//               accessibilityIdentifier: "login-email")
//       .keyboardType(.emailAddress)
//
// D-34 in the type: `Title` has no case without a visible label or placeholder, so such a
// field cannot be written. The one thing the type cannot rule out is an empty string.

struct DSTextField: View {
    enum Title: Equatable, Sendable {
        /// Visible label above the row, `title.section` in `ink.heading`, 8 above the row.
        case titled(String, placeholder: String? = nil)
        /// Placeholder only, in `ink.secondary`.
        case placeholder(String)

        var label: String? {
            guard case let .titled(label, _) = self else { return nil }
            return label
        }

        var prompt: String? {
            switch self {
            case let .titled(_, placeholder): placeholder
            case let .placeholder(placeholder): placeholder
            }
        }

        /// What VoiceOver speaks for the input.
        var accessibilityLabel: String {
            switch self {
            case let .titled(label, _): label
            case let .placeholder(placeholder): placeholder
            }
        }
    }

    enum Lines: CaseIterable, Sendable {
        /// 52 tall, text centered.
        case single
        /// 152 tall, padding 24, text from the top leading corner.
        case multiple
    }

    enum Validation: CaseIterable, Sendable {
        case valid, invalid
    }

    private let title: Title
    @Binding private var text: String
    private let lines: Lines
    private let validation: Validation
    private let accessibilityIdentifier: String
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: Title,
        text: Binding<String>,
        lines: Lines = .single,
        validation: Validation = .valid,
        accessibilityIdentifier: String
    ) {
        self.title = title
        _text = text
        self.lines = lines
        self.validation = validation
        self.accessibilityIdentifier = accessibilityIdentifier
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            if let label = title.label {
                Text(label).dsText(.titleSection)
            }
            DSFieldChrome(
                lines: lines,
                state: DSFieldState(isEnabled: isEnabled, isFocused: isFocused, validation: validation)
            ) {
                TextField(
                    title.accessibilityLabel, text: $text,
                    prompt: title.prompt.map { Text($0).foregroundStyle(DSInk.secondary.color) },
                    axis: lines == .multiple ? .vertical : .horizontal
                )
                .dsText(.body, ink: .input)
                .tint(DSColor.fillPrimary)
                .focused($isFocused)
                .accessibilityIdentifier(accessibilityIdentifier)
            }
            .contentShape(Rectangle())
            .onTapGesture { isFocused = isEnabled }
        }
    }
}

/// What the row looks like. Precedence: disabled, invalid, focused, idle.
enum DSFieldState: CaseIterable, Sendable {
    case idle, focused, invalid, disabled

    init(isEnabled: Bool, isFocused: Bool, validation: DSTextField.Validation) {
        if !isEnabled {
            self = .disabled
        } else if validation == .invalid {
            self = .invalid
        } else {
            self = isFocused ? .focused : .idle
        }
    }
}

/// The row outline around one field in one explicit state. `DSTextField` draws it with the
/// real input, and the catalog draws `.focused` with a static text because an offscreen
/// render cannot focus.
struct DSFieldChrome<Field: View>: View {
    let lines: DSTextField.Lines
    let state: DSFieldState
    @ViewBuilder let field: () -> Field

    var body: some View {
        field()
            .multilineTextAlignment(lines == .single ? .center : .leading)
            .padding(lines == .single ? .horizontal : .all, DSSpacing.space24)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: lines == .single ? .center : .topLeading)
            .dsSurface(.field(state))
            .opacity(state == .disabled ? DSOpacity.disabled : 1)
    }

    private var minHeight: CGFloat {
        lines == .single ? DSControlHeight.field : DSControlHeight.fieldMultiline
    }
}

#if DEBUG
#Preview("DSTextField") {
    ScrollView { DSCatalogSheet(component: .textField) }
}
#endif
