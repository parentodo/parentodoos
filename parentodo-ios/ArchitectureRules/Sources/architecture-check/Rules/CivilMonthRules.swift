import SwiftSyntax

// CIVIL_MONTH_MATH: app code adds years and months only inside the helper functions of Models/CivilMonthMath.swift
// (Calendar.civilDate(byAdding:to:), Calendar.addingCivilMonths(_:to:)), which follow the server's rule
// (functions/src/lifecycle-dates.js addCalendarComponents). Foundation clamps Feb 29 after the year and again after the
// month (F-1), DateComponents built with month + 1 roll over instead of clamping, and RecurrenceRule steps months its
// own way. The exemption is by function name inside that one reviewed file: an overload with the same name there is
// exempt too. Outside those function bodies this refuses:
//  - date(byAdding:) and dates(byAdding:), on any receiver, unless the unit is a literal day, week or time unit, or a
//    DateComponents literal (DateComponents(...), DateComponents.init(...), .init(...)) with only such fields;
//  - matching: and byMatching: with a DateComponents literal that sets month, year, era, yearForWeekOfYear or quarter;
//  - setValue(_:for:) unless the unit is a literal day, week or time unit;
//  - Calendar.RecurrenceRule in any position, and the frequencies .monthly and .yearly;
//  - an unapplied reference whose name carries byAdding; a function type that takes a Calendar.Component,
//    NSCalendar.Unit or DateComponents (with or without Foundation.), or a placeholder (_) and returns a Date;
//  - an argument labelled month, year, era, yearForWeekOfYear or quarter, in any call, whose value has arithmetic
//    (+, -, *, /, %) or steps (advanced(by:), successor(), predecessor());
//  - a write to a member with one of those names whose value has arithmetic or steps, or a compound assignment
//    (k.month = k.month! + 1, k.year += 1, (k.year, k.month) = (..., k.month! + 1)), an inout (&k.month), and a
//    write through a key path naming one (k[keyPath: \.month] = ...);
//  - an initializer declared in an extension of DateComponents (it could rename a label, as init(day:) calling
//    self.init(month:)).
// App identifiers named month or year stay legal: enum cases (.month(year:month:)), stored properties, labels of app
// functions, and plain assignments without arithmetic.
// Not seen (syntax has no types), and why each is still caught or listed in the lane report:
//  - arithmetic done in a local before it reaches a label (let m = month + 1; DateComponents(month: m)) or a write;
//  - a DateComponents variable passed to date(from:), nextDate(matching:) or enumerateDates(matching:);
//  - a typealias of Calendar.Component or DateComponents in a function type;
//  - a generic higher-order call that passes cal.date with no type or label (apply(cal.date, .month, 13, d, false));
//  - date(bySetting:) with a month unit, which sets a field and searches forward instead of adding.
//  The backstop for these is the calendar oracle parity on each schedule path (lane report, "Backstop").
enum CivilMonthRules {
    private static let monthFields: Set<String> = ["month", "year", "era", "yearForWeekOfYear", "quarter"]
    private static let addableUnits: Set<String> = [
        "day", "weekOfYear", "weekOfMonth", "weekday", "weekdayOrdinal", "hour", "minute", "second", "nanosecond",
    ]
    private static let unitBases: Set<String> = [
        "Calendar.Component", "Foundation.Calendar.Component", "NSCalendar.Unit", "Foundation.NSCalendar.Unit", "Component",
    ]
    private static let unitTypes: Set<String> = ["Calendar.Component", "NSCalendar.Unit", "DateComponents"]
    private static let addingNames: Set<String> = ["date", "dates"]
    private static let matchingLabels: Set<String> = ["matching", "byMatching"]
    private static let arithmetic: Set<String> = ["+", "-", "*", "/", "%", "&+", "&-", "&*"]
    private static let compoundAssignment: Set<String> = ["+=", "-=", "*=", "/=", "%=", "&+=", "&-=", "&*="]
    private static let steppers: Set<String> = ["advanced", "successor", "predecessor"]
    private static let recurrenceFrequencies: Set<String> = ["monthly", "yearly"]

    static func checkCall(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        guard let text = ruleText(for: node, context: context) else { return }
        let name = calledName(node.calledExpression)
        for argument in node.arguments {
            let label = argument.label.map { unescaped($0.text) }
            let value = argument.expression
            if let name, addingNames.contains(name), label == "byAdding", !isAddableUnit(value) {
                context.record(text, subject: "'\(name)(byAdding: \(value.trimmedDescription))'", at: argument)
            } else if let label, matchingLabels.contains(label), setsMonthField(value) {
                context.record(text, subject: "'\(label): \(value.trimmedDescription)'", at: argument)
            } else if name == "setValue", label == "for", !isAddableUnit(value) {
                context.record(text, subject: "'setValue(_:for: \(value.trimmedDescription))'", at: argument)
            } else if let label, monthFields.contains(label), movesValue(value) {
                context.record(text, subject: "'\(label): \(value.trimmedDescription)'", at: argument)
            }
        }
    }

    static func checkMember(_ node: MemberAccessExprSyntax, context: TraversalContext) {
        let name = unescaped(node.declName.baseName.text)
        if name == "RecurrenceRule" || recurrenceFrequencies.contains(name) {
            guard let text = ruleText(for: node, context: context) else { return }
            context.record(text, subject: "'\(node.trimmedDescription)' (Calendar.RecurrenceRule)", at: node)
        } else {
            checkByAddingReference(node.declName, at: node, context: context)
        }
    }

    static func checkReference(_ node: DeclReferenceExprSyntax, context: TraversalContext) {
        if unescaped(node.baseName.text) == "RecurrenceRule" {
            guard let text = ruleText(for: node, context: context) else { return }
            context.record(text, subject: "'RecurrenceRule'", at: node)
        } else {
            checkByAddingReference(node, at: node, context: context)
        }
    }

    static func checkTypeName(_ name: TokenSyntax, at node: some SyntaxProtocol, context: TraversalContext) {
        guard unescaped(name.text) == "RecurrenceRule", let text = ruleText(for: node, context: context) else { return }
        context.record(text, subject: "'\(node.trimmedDescription)'", at: node)
    }

    static func checkFunctionType(_ node: FunctionTypeSyntax, context: TraversalContext) {
        guard let text = ruleText(for: node, context: context) else { return }
        let returnsDate = node.returnClause.type.trimmedDescription.hasPrefix("Date")
        for parameter in node.parameters {
            var type = parameter.type.trimmedDescription.trimmingCharacters(in: ["?", "!"])
            if type.hasPrefix("Foundation.") { type.removeFirst("Foundation.".count) }
            if unitTypes.contains(type) {
                context.record(text, subject: "a function type taking '\(type)'", at: parameter)
            } else if type == "_", returnsDate {
                context.record(text, subject: "a function type with a placeholder parameter that returns a Date", at: parameter)
            }
        }
    }

    static func checkInitializer(_ node: InitializerDeclSyntax, context: TraversalContext) {
        guard let extended = enclosingExtension(of: node), ["DateComponents", "Foundation.DateComponents"].contains(extended),
              let text = ruleText(for: node, context: context) else { return }
        context.record(text, subject: "an initializer in an extension of DateComponents", at: node)
    }

    static func checkAssignment(_ node: SequenceExprSyntax, context: TraversalContext) {
        let elements = Array(node.elements)
        guard elements.count >= 3, let text = ruleText(for: node, context: context) else { return }
        for index in 1..<(elements.count - 1) {
            let isAssignment = elements[index].is(AssignmentExprSyntax.self)
            let op = elements[index].as(BinaryOperatorExprSyntax.self)?.operator.text
            let isCompound = op.map(compoundAssignment.contains) ?? false
            guard isAssignment || isCompound else { continue }
            let targets = writtenMonthMembers(elements[index - 1])
            guard !targets.isEmpty else { continue }
            if isAssignment, !elements[(index + 1)...].contains(where: movesValue) { continue }
            for target in targets {
                context.record(text, subject: "a write to '\(target.trimmedDescription)'", at: target)
            }
        }
    }

    static func checkInOut(_ node: InOutExprSyntax, context: TraversalContext) {
        guard let member = stripped(node.expression).as(MemberAccessExprSyntax.self), member.base != nil,
              monthFields.contains(unescaped(member.declName.baseName.text)),
              let text = ruleText(for: node, context: context) else { return }
        context.record(text, subject: "'\(node.trimmedDescription)' (inout)", at: node)
    }

    // MARK: - Shapes

    private static func checkByAddingReference(
        _ name: DeclReferenceExprSyntax, at node: some SyntaxProtocol, context: TraversalContext
    ) {
        guard let labels = name.argumentNames?.arguments.map({ unescaped($0.name.text) }),
              labels.contains("byAdding"), addingNames.contains(unescaped(name.baseName.text)),
              let text = ruleText(for: node, context: context) else { return }
        context.record(text, subject: "'\(name.trimmedDescription)'", at: node)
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

    private static func enclosingExtension(of node: some SyntaxProtocol) -> String? {
        var current = node.parent
        while let parent = current {
            if let ext = parent.as(ExtensionDeclSyntax.self) { return ext.extendedType.trimmedDescription }
            current = parent.parent
        }
        return nil
    }

    private static func calledName(_ callee: ExprSyntax) -> String? {
        if let member = callee.as(MemberAccessExprSyntax.self) { return unescaped(member.declName.baseName.text) }
        if let reference = callee.as(DeclReferenceExprSyntax.self) { return unescaped(reference.baseName.text) }
        return nil
    }

    /// DateComponents(...), DateComponents.init(...), Foundation.DateComponents(...) or a base-less .init(...).
    private static func isComponentsLiteral(_ value: ExprSyntax) -> FunctionCallExprSyntax? {
        guard let call = value.as(FunctionCallExprSyntax.self) else { return nil }
        let callee = call.calledExpression.trimmedDescription
        if ["DateComponents", "Foundation.DateComponents", "DateComponents.init", ".init"].contains(callee) { return call }
        return nil
    }

    private static func isAddableUnit(_ value: ExprSyntax) -> Bool {
        if let member = value.as(MemberAccessExprSyntax.self) {
            let base = member.base?.trimmedDescription
            return addableUnits.contains(unescaped(member.declName.baseName.text))
                && (base == nil || unitBases.contains(base ?? ""))
        }
        guard let call = isComponentsLiteral(value) else { return false }
        return call.arguments.allSatisfy { argument in
            argument.label.map { addableUnits.contains(unescaped($0.text)) } ?? false
        }
    }

    private static func setsMonthField(_ value: ExprSyntax) -> Bool {
        guard let call = isComponentsLiteral(value) else { return false }
        return call.arguments.contains { argument in
            argument.label.map { monthFields.contains(unescaped($0.text)) } ?? false
        }
    }

    /// Arithmetic or a stepping call anywhere in the value.
    private static func movesValue(_ value: ExprSyntax) -> Bool {
        for token in value.tokens(viewMode: .sourceAccurate) {
            if case .binaryOperator(let op) = token.tokenKind, arithmetic.contains(op) { return true }
            if case .identifier(let name) = token.tokenKind, steppers.contains(name),
               token.parent?.parent?.is(MemberAccessExprSyntax.self) == true { return true }
        }
        return false
    }

    /// The month or year members an assignment target writes: k.month, k.year!, a tuple of them, or a key path
    /// subscript naming one.
    private static func writtenMonthMembers(_ target: ExprSyntax) -> [ExprSyntax] {
        let expression = stripped(target)
        if let tuple = expression.as(TupleExprSyntax.self) {
            return tuple.elements.flatMap { writtenMonthMembers($0.expression) }
        }
        if let member = expression.as(MemberAccessExprSyntax.self), member.base != nil,
           monthFields.contains(unescaped(member.declName.baseName.text)) {
            return [ExprSyntax(member)]
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           subscriptCall.arguments.contains(where: { argument in
               argument.label?.text == "keyPath" && namesMonthField(argument.expression)
           }) {
            return [ExprSyntax(subscriptCall)]
        }
        return []
    }

    private static func namesMonthField(_ value: ExprSyntax) -> Bool {
        guard let keyPath = value.as(KeyPathExprSyntax.self) else { return false }
        return keyPath.components.contains { component in
            guard let property = component.component.as(KeyPathPropertyComponentSyntax.self) else { return false }
            return monthFields.contains(unescaped(property.declName.baseName.text))
        }
    }

    private static func stripped(_ value: ExprSyntax) -> ExprSyntax {
        var expression = value
        while true {
            if let unwrapped = expression.as(ForceUnwrapExprSyntax.self) {
                expression = unwrapped.expression
            } else if let chained = expression.as(OptionalChainingExprSyntax.self) {
                expression = chained.expression
            } else {
                return expression
            }
        }
    }

    private static func unescaped(_ name: String) -> String {
        name.trimmingCharacters(in: ["`"])
    }
}
