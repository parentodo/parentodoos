import Foundation
import SwiftParser
import SwiftSyntax

struct Finding {
    let position: AbsolutePosition
    let rule: String
    let message: String
}

final class HashValueVisitor: SyntaxVisitor {
    private(set) var findings: [Finding] = []

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        if node.declName.baseName.text == "hashValue" {
            findings.append(Finding(position: node.positionAfterSkippingLeadingTrivia, rule: "HABIT_ID",
                                    message: "hashValue is not stable across launches; use a deterministic notification identifier"))
        }
        return .visitChildren
    }
}

final class CadenceVisitor: SyntaxVisitor {
    private(set) var findings: [Finding] = []
    private var targetFunctionDepth = 0

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if ["repeatingDateComponents", "triggerDateComponents"].contains(node.name.text) { targetFunctionDepth += 1 }
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        if ["repeatingDateComponents", "triggerDateComponents"].contains(node.name.text) { targetFunctionDepth -= 1 }
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard targetFunctionDepth > 0,
              let call = node.calledExpression.as(MemberAccessExprSyntax.self),
              call.declName.baseName.text == "contains" else { return .visitChildren }
        let memberName = call.base?.as(MemberAccessExprSyntax.self)?.declName.baseName.text
        let referenceName = call.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        guard memberName == "identifier" || referenceName == "identifier" else { return .visitChildren }
        findings.append(Finding(position: node.positionAfterSkippingLeadingTrivia, rule: "CADENCE_IDENTIFIER",
                                message: "do not infer repeating cadence from identifier substrings; use typed cadence"))
        return .visitChildren
    }
}

final class BriefingCadenceVisitor: SyntaxVisitor {
    private(set) var findings: [Finding] = []
    private(set) var descriptorCount = 0

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "NotificationDescriptor" else {
            return .visitChildren
        }
        descriptorCount += 1
        let cadence = node.arguments.first { $0.label?.text == "cadence" }?.expression.as(MemberAccessExprSyntax.self)
        let base = cadence?.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        guard cadence?.declName.baseName.text == "once",
              cadence?.base == nil || base == "NotificationCadence" else {
            findings.append(Finding(position: node.positionAfterSkippingLeadingTrivia, rule: "BRIEFING_ONCE",
                                    message: "Todo preview briefings must use cadence: .once; recalculate the next eligible trigger"))
            return .visitChildren
        }
        return .visitChildren
    }
}

final class ToggleIndexVisitor: SyntaxVisitor {
    private(set) var findings: [Finding] = []
    private let targetNames: Set<String> = ["TodoToggleContext", "TodoToggleToken", "TodoMutationToken", "TodoToggleMutationToken", "TodoRollbackToken"]

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        guard targetNames.contains(node.name.text) else { return .visitChildren }
        for member in node.memberBlock.members {
            guard let declaration = member.decl.as(VariableDeclSyntax.self),
                  !declaration.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }) else { continue }
            for binding in declaration.bindings {
                let isStored: Bool
                if let block = binding.accessorBlock {
                    if case let .accessors(accessors) = block.accessors {
                        isStored = accessors.allSatisfy { ["willSet", "didSet"].contains($0.accessorSpecifier.text) }
                    } else {
                        isStored = false
                    }
                } else {
                    isStored = true
                }
                guard isStored,
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                      name.lowercased().hasSuffix("index") else { continue }
                findings.append(Finding(position: binding.positionAfterSkippingLeadingTrivia, rule: "TODO_TOGGLE_INDEX",
                                        message: "do not store a transient collection index in a Todo mutation token"))
            }
        }
        return .visitChildren
    }
}

guard CommandLine.arguments.count == 7 else {
    fputs("error: expected scheduler, reconciliation, Todo toggle, descriptor, briefing producer, and Models directory paths\n", stderr)
    exit(2)
}
var failed = false
let modelsPath = CommandLine.arguments[6]
var directoryError = false
let modelsURL = URL(fileURLWithPath: modelsPath, isDirectory: true)
guard let enumerator = FileManager.default.enumerator(at: modelsURL, includingPropertiesForKeys: nil, errorHandler: { url, error in
    fputs("\(url.path):1: error: [AUDIT_SOURCE] cannot enumerate Models: \(error)\n", stderr)
    directoryError = true
    return false
}) else {
    fputs("\(modelsPath):1: error: [AUDIT_SOURCE] cannot enumerate Models\n", stderr)
    exit(1)
}
var modelFiles: [String] = []
for case let url as URL in enumerator where url.pathExtension == "swift" {
    modelFiles.append(url.path)
}
if directoryError || modelFiles.isEmpty {
    fputs("\(modelsPath):1: error: [AUDIT_SOURCE] Models enumeration failed or found no Swift files\n", stderr)
    exit(1)
}
let requiredPaths = Array(CommandLine.arguments[1...5])
let paths = requiredPaths + modelFiles.sorted().filter { !requiredPaths.contains($0) }
for (offset, path) in paths.enumerated() {
    do {
        let source = try String(contentsOfFile: path, encoding: .utf8)
        let tree = Parser.parse(source: source)
        if tree.hasError {
            fputs("\(path):1: error: [AUDIT_SOURCE] Swift source could not be parsed\n", stderr)
            failed = true
            continue
        }
        let findings: [Finding]
        switch offset {
        case 0:
            let visitor = HashValueVisitor(viewMode: .sourceAccurate)
            visitor.walk(tree)
            findings = visitor.findings
        case 1, 3:
            let visitor = CadenceVisitor(viewMode: .sourceAccurate)
            visitor.walk(tree)
            findings = visitor.findings
        case 4:
            let visitor = BriefingCadenceVisitor(viewMode: .sourceAccurate)
            visitor.walk(tree)
            findings = visitor.findings
            if visitor.descriptorCount == 0 {
                fputs("\(path):1: error: [BRIEFING_ONCE] expected the current BriefingScheduler NotificationDescriptor producer\n", stderr)
                failed = true
            }
        default:
            let visitor = ToggleIndexVisitor(viewMode: .sourceAccurate)
            visitor.walk(tree)
            findings = visitor.findings
        }
        let converter = SourceLocationConverter(fileName: path, tree: tree)
        for finding in findings {
            let location = converter.location(for: finding.position)
            fputs("\(path):\(location.line):\(location.column): error: [\(finding.rule)] \(finding.message)\n", stderr)
            failed = true
        }
    } catch {
        fputs("\(path):1: error: [AUDIT_SOURCE] cannot read source: \(error)\n", stderr)
        failed = true
    }
}
if failed { exit(1) }
