import SwiftSyntax

// CIVIL_MONTH_MATH: app code adds years and months only inside the helper functions of Models/CivilMonthMath.swift
// (Calendar.civilDate(byAdding:to:), Calendar.addingCivilMonths(_:to:)), which follow the server's rule. Foundation
// clamps Feb 29 after the year and again after the month (F-1), and DateComponents built with month + 1 roll over
// instead of clamping. Outside those function bodies this refuses:
//  - date(byAdding:) and dates(byAdding:), on any receiver (Calendar, NSCalendar, none), unless the unit is a literal
//    day, week or time unit, or a DateComponents(...) literal with only such fields. A variable is refused because the
//    check cannot see what it holds.
//  - nextDate(matching:), enumerateDates(matching:) and date(...matching:) with a DateComponents(...) literal that sets
//    month, year, era, yearForWeekOfYear or quarter.
//  - an unapplied reference whose name carries byAdding, and a function type that takes a Calendar.Component,
//    NSCalendar.Unit or DateComponents (the form that picks cal.date by its type).
//  - arithmetic in a month, year, era, yearForWeekOfYear or quarter argument of DateComponents(...), and an arithmetic
//    or compound assignment to a member with one of those names (k.month = k.month! + 1, k.year += 1).
// Not seen (syntax has no types): arithmetic done in a local before DateComponents(month: m); a typealias of
// Calendar.Component in a function type; a DateComponents variable passed to nextDate(matching:) or date(from:);
// date(bySetting:), which sets a field and searches forward.
enum CivilMonthRules {
    private static let monthFields: Set<String> = ["month", "year", "era", "yearForWeekOfYear", "quarter"]
    private static let addableUnits: Set<String> = [
        "day", "weekOfYear", "weekOfMonth", "weekday", "weekdayOrdinal", "hour", "minute", "second", "nanosecond",
    ]
    private static let unitBases: Set<String> = ["Calendar.Component", "NSCalendar.Unit", "Component"]
    private static let unitTypes: Set<String> = ["Calendar.Component", "NSCalendar.Unit", "DateComponents"]
    private static let addingNames: Set<String> = ["date", "dates"]
    private static let matchingNames: Set<String> = ["date", "dates", "nextDate", "enumerateDates"]
    private static let arithmetic: Set<String> = ["+", "-", "*", "/", "%", "&+", "&-", "&*"]
    private static let compoundAssignment: Set<String> = ["+=", "-=", "*=", "/=", "%="]

    static func checkCall(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        guard let text = ruleText(for: node, context: context),
              let name = calledName(node.calledExpression) else { return }
        for argument in node.arguments {
            let label = argument.label.map { unescaped($0.text) }
            let value = argument.expression
            if addingNames.contains(name), label == "byAdding", !isAddableUnit(value) {
                context.record(text, subject: "'\(name)(byAdding: \(value.trimmedDescription))'", at: argument)
            } else if matchingNames.contains(name), label == "matching", setsMonthField(value) {
                context.record(text, subject: "'\(name)(matching: \(value.trimmedDescription))'", at: argument)
            } else if name == "DateComponents", let label, monthFields.contains(label), hasArithmetic(value) {
                context.record(text, subject: "'DateComponents(\(label): \(value.trimmedDescription))'", at: argument)
            }
        }
    }

    static func checkReference(_ name: DeclReferenceExprSyntax, at node: some SyntaxProtocol, context: TraversalContext) {
        guard let labels = name.argumentNames?.arguments.map({ unescaped($0.name.text) }),
              labels.contains("byAdding"),
              addingNames.contains(unescaped(name.baseName.text)),
              let text = ruleText(for: node, context: context) else { return }
        context.record(text, subject: "'\(name.trimmedDescription)'", at: node)
    }

    static func checkFunctionType(_ node: FunctionTypeSyntax, context: TraversalContext) {
        guard let text = ruleText(for: node, context: context) else { return }
        for parameter in node.parameters {
            let type = parameter.type.trimmedDescription.trimmingCharacters(in: ["?", "!"])
            guard unitTypes.contains(type) else { continue }
            context.record(text, subject: "a function type taking '\(type)'", at: parameter)
        }
    }

    static func checkAssignment(_ node: SequenceExprSyntax, context: TraversalContext) {
        let elements = Array(node.elements)
        guard elements.count >= 3, let text = ruleText(for: node, context: context) else { return }
        for index in 1..<(elements.count - 1) {
            let isAssignment = elements[index].is(AssignmentExprSyntax.self)
            let op = elements[index].as(BinaryOperatorExprSyntax.self)?.operator.text
            guard isAssignment || op.map(compoundAssignment.contains) == true,
                  let member = assignedMember(elements[index - 1]), monthFields.contains(member) else { continue }
            let rhs = elements[(index + 1)...]
            if isAssignment, !rhs.contains(where: hasArithmetic) { continue }
            context.record(text, subject: "'\(elements[index - 1].trimmedDescription) \(elements[index].trimmedDescription) ...'", at: elements[index - 1])
        }
    }

    private static func ruleText(for node: some SyntaxProtocol, context: TraversalContext) -> RuleText? {
        for rule in context.rules {
            guard case let .forbidFoundationMonthMath(helperFile, helperFunctions, text) = rule else { continue }
            if context.relativePath == helperFile, let function = enclosingFunction(of: node),
               helperFunctions.contains(function) { return nil }
            return text
        }
        return nil
    }

    private static func enclosingFunction(of node: some SyntaxProtocol) -> String? {
        var current = node.parent
        while let parent = current {
            if let function = parent.as(FunctionDeclSyntax.self) { return unescaped(function.name.text) }
            current = parent.parent
        }
        return nil
    }

    private static func calledName(_ callee: ExprSyntax) -> String? {
        if let member = callee.as(MemberAccessExprSyntax.self) {
            let name = unescaped(member.declName.baseName.text)
            if name == "init", let base = member.base.flatMap(calledName) { return base }
            return name
        }
        if let reference = callee.as(DeclReferenceExprSyntax.self) { return unescaped(reference.baseName.text) }
        return nil
    }

    private static func isAddableUnit(_ value: ExprSyntax) -> Bool {
        if let member = value.as(MemberAccessExprSyntax.self) {
            let base = member.base?.trimmedDescription
            return addableUnits.contains(unescaped(member.declName.baseName.text))
                && (base == nil || unitBases.contains(base ?? ""))
        }
        guard let call = value.as(FunctionCallExprSyntax.self), calledName(call.calledExpression) == "DateComponents"
        else { return false }
        return call.arguments.allSatisfy { argument in
            argument.label.map { addableUnits.contains(unescaped($0.text)) } ?? false
        }
    }

    private static func setsMonthField(_ value: ExprSyntax) -> Bool {
        guard let call = value.as(FunctionCallExprSyntax.self), calledName(call.calledExpression) == "DateComponents"
        else { return false }
        return call.arguments.contains { argument in
            argument.label.map { monthFields.contains(unescaped($0.text)) } ?? false
        }
    }

    private static func assignedMember(_ target: ExprSyntax) -> String? {
        var expression = target
        while true {
            if let unwrapped = expression.as(ForceUnwrapExprSyntax.self) {
                expression = unwrapped.expression
            } else if let chained = expression.as(OptionalChainingExprSyntax.self) {
                expression = chained.expression
            } else {
                break
            }
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.base != nil else { return nil }
        return unescaped(member.declName.baseName.text)
    }

    private static func hasArithmetic(_ value: ExprSyntax) -> Bool {
        value.tokens(viewMode: .sourceAccurate).contains { token in
            if case .binaryOperator(let op) = token.tokenKind { return arithmetic.contains(op) }
            return false
        }
    }

    private static func unescaped(_ name: String) -> String {
        name.trimmingCharacters(in: ["`"])
    }
}
