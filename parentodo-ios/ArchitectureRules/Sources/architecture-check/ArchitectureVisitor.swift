import SwiftSyntax

// =============================================================================
// ArchitectureVisitor
// =============================================================================
//
// A SwiftSyntax SyntaxVisitor that walks a parsed Swift file (AST) and
// collects Violations for any LayerRules that are broken.
//
// This is the core of the SwiftSyntax-based approach: instead of matching
// text patterns with grep, we inspect actual AST nodes:
//
//   ImportDeclSyntax       → for import checks
//   ClassDeclSyntax        → for @Observable requirement + class-based View check
//   VariableDeclSyntax     → for 'var body: some View' detection in ViewModel files
// =============================================================================

final class ArchitectureVisitor: SyntaxVisitor {
    private(set) var violations: [Violation] = []

    private let filePath: String
    private let rules: [LayerRule]
    private let converter: SourceLocationConverter

    init(filePath: String, rules: [LayerRule], converter: SourceLocationConverter) {
        self.filePath = filePath
        self.rules = rules
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    // =========================================================================
    // MARK: - Import declarations
    //
    // Handles rules: forbidImport
    //
    // For `import FirebaseFirestore`:
    //   node.path = [AccessPathComponentSyntax("FirebaseFirestore")]
    //   importedModule = "FirebaseFirestore"
    //
    // For `import Firebase.Auth`:
    //   importedModule = "Firebase.Auth"
    // =========================================================================

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        let importedModule = node.path.map(\.name.text).joined(separator: ".")
        let location = node.startLocation(converter: converter)

        for rule in rules {
            guard case let .forbidImport(pattern, ruleID, message, fix) = rule else { continue }

            // Match: "Firebase" pattern catches "Firebase", "FirebaseFirestore", "Firebase.Auth", etc.
            let isMatch = importedModule == pattern
                || importedModule.hasPrefix(pattern + ".")
                || importedModule.hasPrefix(pattern + "F") // e.g. FirebaseFirestore
                || importedModule.hasPrefix(pattern) && importedModule.count > pattern.count

            guard isMatch else { continue }

            violations.append(Violation(
                file: filePath,
                line: location.line,
                column: location.column,
                ruleID: ruleID,
                message: "import '\(importedModule)' is forbidden in this layer. \(message)",
                fix: fix
            ))
        }

        return .skipChildren
    }

    // =========================================================================
    // MARK: - Class declarations
    //
    // Handles rules: requireAnnotationOnClass, forbidClassConformingToView
    //
    // Example 1 — ViewModel must be @Observable:
    //   @Observable          ← AttributeSyntax with attributeName "Observable"
    //   final class HomeViewModel { ... }
    //
    // Example 2 — View must not be a class:
    //   class HomeView: View { ... }  ← ClassDeclSyntax with inheritance "View"
    // =========================================================================

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        let className = node.name.text
        let location = node.startLocation(converter: converter)

        for rule in rules {
            switch rule {

            // -----------------------------------------------------------------
            // requireAnnotationOnClass:
            // Only checks classes whose name ends with classNameSuffix.
            // e.g. suffix "ViewModel" → only checks "HomeViewModel", not helpers.
            // -----------------------------------------------------------------
            case let .requireAnnotationOnClass(annotation, classNameSuffix, ruleID, message, fix):
                guard className.hasSuffix(classNameSuffix) else { break }

                let hasAnnotation = node.attributes.contains { element in
                    // AttributeSyntax.attributeName is IdentifierTypeSyntax in SwiftSyntax 600
                    element.as(AttributeSyntax.self)?.attributeName.trimmedDescription == annotation
                }

                guard !hasAnnotation else { break }

                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'\(className)': \(message)",
                    fix: fix
                ))

            // -----------------------------------------------------------------
            // forbidClassConformingToView:
            // Detects `class FooView: View` — should always be `struct FooView: View`.
            // Checks inheritanceClause for "View" type conformance.
            // -----------------------------------------------------------------
            case let .forbidClassConformingToView(ruleID, message, fix):
                let conformsToView = node.inheritanceClause?.inheritedTypes.contains { inherited in
                    inherited.type.trimmedDescription == "View"
                } ?? false

                guard conformsToView else { break }

                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'class \(className): View' \(message)",
                    fix: fix
                ))

            default:
                break
            }
        }

        return .visitChildren
    }

    // =========================================================================
    // MARK: - Variable declarations
    //
    // Handles rules: forbidViewBody
    //
    // Detects `var body: some View { ... }` in ViewModel files.
    // This means a SwiftUI View was accidentally placed in the ViewModel layer.
    //
    // AST for `var body: some View`:
    //   VariableDeclSyntax
    //     bindingSpecifier: "var"
    //     bindings[0]:
    //       pattern: IdentifierPatternSyntax(identifier: "body")
    //       typeAnnotation: TypeAnnotationSyntax
    //         type: SomeOrAnyTypeSyntax (trimmedDescription: "some View")
    // =========================================================================

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for rule in rules {
            guard case let .forbidViewBody(ruleID, message, fix) = rule else { continue }

            for binding in node.bindings {
                // Check: identifier is named "body"
                guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                      pattern.identifier.text == "body" else { continue }

                // Check: type annotation references "View"
                // trimmedDescription handles: "some View", "View", "any View"
                guard let typeAnnotation = binding.typeAnnotation else { continue }
                let typeText = typeAnnotation.type.trimmedDescription
                guard typeText.contains("View") else { continue }

                let location = node.startLocation(converter: converter)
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

        return .visitChildren
    }
}
