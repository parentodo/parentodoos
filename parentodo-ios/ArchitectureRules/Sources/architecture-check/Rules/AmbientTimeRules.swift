import SwiftSyntax

// Reads of the device clock and calendar. The seam file owns them; every other file
// takes "now" and the calendar from its caller, so a test can pin both.
enum AmbientTimeRules {
    private static let calendarTypes: Set<String> = ["Calendar", "TimeZone"]
    private static let currentMembers: Set<String> = ["current", "autoupdatingCurrent"]

    static func checkCall(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        guard let callee = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text else { return }

        for rule in context.rules {
            switch rule {
            case let .forbidAmbientTime(seamFiles, _, now, fallback):
                guard callee == "Date", node.arguments.isEmpty, node.trailingClosure == nil,
                      !seamFiles.contains(context.relativePath) else { continue }
                context.record(isNilFallback(node) ? fallback : now, subject: "'Date()'", at: node)
            case let .forbidInitializerLabel(typeName, label, allowedFiles, text):
                guard callee == typeName, node.arguments.first?.label?.text == label,
                      !allowedFiles.contains(context.relativePath) else { continue }
                context.record(text, subject: "'\(typeName)(\(label):)'", at: node)
            default:
                continue
            }
        }
    }

    static func checkMemberAccess(_ node: MemberAccessExprSyntax, context: TraversalContext) {
        let member = node.declName.baseName.text
        let base = node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text

        for rule in context.rules {
            guard case let .forbidAmbientTime(seamFiles, calendar, now, fallback) = rule,
                  !seamFiles.contains(context.relativePath) else { continue }

            if let base, calendarTypes.contains(base), currentMembers.contains(member) {
                context.record(calendar, subject: "'\(base).\(member)'", at: node)
            } else if base == "Date", member == "now" {
                context.record(isNilFallback(node) ? fallback : now, subject: "'Date.now'", at: node)
            } else if base == "Date", member == "init", !isInitializerCallWithArguments(node) {
                context.record(now, subject: "'Date.init'", at: node)
            } else if node.base == nil, member == "now", isNilFallback(node) {
                context.record(fallback, subject: "'.now'", at: node)
            }
        }
    }

    /// `calendar: Calendar = .current` and `now: Date = .now`, as a parameter or a stored property.
    static func checkDefault(type: TypeSyntax?, value: ExprSyntax?, context: TraversalContext) {
        guard let type, let value = value?.as(MemberAccessExprSyntax.self), value.base == nil else { return }
        let typeName = type.trimmedDescription.replacingOccurrences(of: "?", with: "")
        let member = value.declName.baseName.text

        for rule in context.rules {
            guard case let .forbidAmbientTime(seamFiles, calendar, now, _) = rule,
                  !seamFiles.contains(context.relativePath) else { continue }

            if calendarTypes.contains(typeName), currentMembers.contains(member) {
                context.record(calendar, subject: "'\(typeName) = .\(member)'", at: value)
            } else if typeName == "Date", member == "now" {
                context.record(now, subject: "'Date = .now'", at: value)
            }
        }
    }

    private static func isNilFallback(_ node: some SyntaxProtocol) -> Bool {
        guard let list = node.parent?.as(ExprListSyntax.self) else { return false }
        let elements = Array(list)
        guard let index = elements.firstIndex(where: { $0.id == node.id }), index > 0 else { return false }
        return elements[index - 1].as(BinaryOperatorExprSyntax.self)?.operator.text == "??"
    }

    private static func isInitializerCallWithArguments(_ node: MemberAccessExprSyntax) -> Bool {
        guard let call = node.parent?.as(FunctionCallExprSyntax.self),
              call.calledExpression.id == node.id else { return false }
        return !call.arguments.isEmpty
    }
}
