import SwiftSyntax

// Shared per-file traversal state. ArchitectureVisitor owns one context and hands
// it to each rule family, so a rule never re-derives a location and never keeps
// its own copy of the enclosing function/closure stack.
final class TraversalContext {
    struct IntentFunction {
        let forbiddenTargetPrefixes: [String]
        let ruleID: String
        let message: String
        let fix: String
    }

    struct ClosureFrame {
        var calls: [String] = []
        var assigns: [String] = []
    }

    let filePath: String
    /// Path below Parentodo/Sources/, the key the ratchet baseline and allow lists use.
    let relativePath: String
    let rules: [LayerRule]
    let converter: SourceLocationConverter
    /// The UI types of the whole tree and the protocols a UI type adopts, collected before any file is checked.
    let uiTypes: UIBoundaryRules.UITypeSets

    private(set) var violations: [Violation] = []

    /// One entry per enclosing function; nil means that function does not ask for
    /// a confirmation, so `last` answers the question for the innermost one only.
    var intentFunctions: [IntentFunction?] = []

    /// One frame per enclosing closure, innermost last.
    var closures: [ClosureFrame] = []

    /// The names bound to an error in a function, initializer, closure or accessor, by what binds them.
    var errorBindings: [SyntaxIdentifier: Set<String>] = [:]

    init(
        filePath: String, relativePath: String, rules: [LayerRule], converter: SourceLocationConverter,
        uiTypes: UIBoundaryRules.UITypeSets = UIBoundaryRules.UITypeSets()
    ) {
        self.filePath = filePath
        self.relativePath = relativePath
        self.rules = rules
        self.converter = converter
        self.uiTypes = uiTypes
    }

    func location(of node: some SyntaxProtocol) -> SourceLocation {
        node.startLocation(converter: converter)
    }

    func record(_ text: RuleText, subject: String, at node: some SyntaxProtocol) {
        record(ruleID: text.ruleID, message: "\(subject): \(text.message)", fix: text.fix, at: location(of: node))
    }

    func record(ruleID: String, message: String, fix: String, at location: SourceLocation) {
        violations.append(Violation(
            file: filePath,
            line: location.line,
            column: location.column,
            ruleID: ruleID,
            message: message,
            fix: fix
        ))
    }
}
