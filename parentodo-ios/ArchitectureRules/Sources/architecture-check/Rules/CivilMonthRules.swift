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
//  - an extension of DateComponents, Calendar, NSCalendar or NSDateComponents (or a type nested in one) outside the
//    helper file, except the members the rule's config allows by file, type and name, each with a reason
//    (LayerConfig+Sources.swift); a new member or a conformance there is refused too. The body checks above still
//    apply inside them.
//    Inside a DateComponents or NSDateComponents extension a bare month or year is self.month, so a bare write or inout
//    is refused; a local with that name there is refused too;
//  - an initializer in a DateComponents extension of the helper file (it could rename a label, as init(day:) calling
//    self.init(month:)).
// Type names are compared after one normalizer (normalizedType): it reads the tokens without comments or backticks,
// then removes a leading Foundation. or Swift., one pair of parentheses, a trailing ? or !, and Optional<X>, for
// parameters, results, extended types, unit bases and callees. A placeholder result (-> _) counts as a Date.
// App identifiers named month or year stay legal: enum cases (.month(year:month:)), stored properties, labels of app
// functions, and plain assignments without arithmetic.
// Not seen (syntax has no types), and why each is still caught or listed in the lane report:
//  - arithmetic done in a local before it reaches a label (let m = month + 1; DateComponents(month: m)) or a write;
//  - a DateComponents variable passed to date(from:), nextDate(matching:) or enumerateDates(matching:);
//  - a typealias of a date type, in a function type or as an extended type (typealias DC = DateComponents; extension DC);
//  - an extension of a generic type or protocol constrained to a date type (extension Optional where Wrapped == ...);
//  - a key path held in a variable or passed to a generic setter (let kp = \DateComponents.month; k[keyPath: kp] = v);
//  - a value computed by a prefix operator or a function (k.month = -(~k.month!), m.addingReportingOverflow(1));
//  - an overload or nested type that reuses an allowed member name in an allowed extension (members are allowed by
//    name); the body checks still apply inside it;
//  - a placeholder function type whose result is not spelled Date or _ ((_, Date, Bool) -> Any? = cal.date);
//  - a subclass of NSDateComponents or NSCalendar with a bare month write (bare names are self.month only inside an
//    extension);
//  - a protocol extension with a bare month write; a date type can conform to it only in the helper file, because a
//    conformance on any other date-type extension is refused;
//  - a generic higher-order call that passes cal.date with no type or label (apply(cal.date, .month, 13, d, false));
//  - date(bySetting:) with a month unit, which sets a field and searches forward instead of adding.
//  The lane report ("Backstop") lists which schedule paths have a calendar oracle parity suite behind them and which
//  do not.
enum CivilMonthRules {
    private static let monthFields: Set<String> = ["month", "year", "era", "yearForWeekOfYear", "quarter"]
    private static let addableUnits: Set<String> = [
        "day", "weekOfYear", "weekOfMonth", "weekday", "weekdayOrdinal", "hour", "minute", "second", "nanosecond",
    ]
    private static let unitBases: Set<String> = ["Calendar.Component", "NSCalendar.Unit", "Component"]
    private static let unitTypes: Set<String> = ["Calendar.Component", "NSCalendar.Unit", "DateComponents", "NSDateComponents"]
    private static let dateTypes: Set<String> = ["DateComponents", "Calendar", "NSCalendar", "NSDateComponents"]
    private static let componentsTypes: Set<String> = ["DateComponents", "NSDateComponents"]
    private static let componentsCallees: Set<String> = ["DateComponents", "DateComponents.init", ".init"]
    private static let setValueLabels: Set<String> = ["for", "forComponent"]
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
            } else if name == "setValue", let label, setValueLabels.contains(label), !isAddableUnit(value) {
                context.record(text, subject: "'setValue(_:\(label): \(value.trimmedDescription))'", at: argument)
            } else if let label, monthFields.contains(label), movesValue(value) {
                context.record(text, subject: "'\(label): \(value.trimmedDescription)'", at: argument)
            }
        }
    }

    static func checkMember(_ node: MemberAccessExprSyntax, context: TraversalContext) {
        let name = unescaped(node.declName.baseName.text)
        if name == "RecurrenceRule" {
            guard let text = ruleText(for: node, context: context) else { return }
            context.record(text, subject: "'\(node.trimmedDescription)' (Calendar.RecurrenceRule)", at: node)
        } else if recurrenceFrequencies.contains(name) {
            guard let text = ruleText(for: node, context: context) else { return }
            context.record(
                text,
                subject: "'\(node.trimmedDescription)' (a Calendar.RecurrenceRule frequency; an app enum case with this name needs another name)",
                at: node
            )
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
        let result = normalizedType(node.returnClause.type)
        let returnsDate = result.hasPrefix("Date") || result == "_"
        for parameter in node.parameters {
            let type = normalizedType(parameter.type)
            if unitTypes.contains(type) {
                context.record(text, subject: "a function type taking '\(type)'", at: parameter)
            } else if type == "_", returnsDate {
                context.record(text, subject: "a function type with a placeholder parameter that returns a Date", at: parameter)
            }
        }
    }

    /// Outside the helper file an extension of a date type is refused; in it, an initializer of DateComponents is.
    static func checkInitializer(_ node: InitializerDeclSyntax, context: TraversalContext) {
        guard let rule = rule(in: context), context.relativePath == rule.helperFile,
              let extended = enclosingExtension(of: node), componentsTypes.contains(extended) else { return }
        context.record(rule.text, subject: "an initializer in an extension of \(extended)", at: node)
    }

    static func checkExtension(_ node: ExtensionDeclSyntax, context: TraversalContext) {
        let extended = normalizedType(node.extendedType)
        guard isDateType(extended), let rule = rule(in: context), context.relativePath != rule.helperFile else { return }
        guard let allowed = rule.allowedExtensions.first(where: {
            $0.file == context.relativePath && $0.type == extended
        }) else {
            context.record(rule.text, subject: "an extension of \(extended) outside \(rule.helperFile) (write a function that takes the value; the allowed extensions are in LayerConfig+Sources.swift)", at: node.extendedType)
            return
        }
        if let inheritance = node.inheritanceClause {
            context.record(
                rule.text,
                subject: "a conformance in the allowed extension of \(extended) (a protocol extension can write month there)",
                at: inheritance
            )
        }
        for member in node.memberBlock.members {
            for name in memberNames(member.decl) where !allowed.members.contains(name) {
                context.record(rule.text, subject: "a new member '\(name)' in the allowed extension of \(extended) (write a function that takes the value)", at: member)
            }
        }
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
        guard namesMonthMember(stripped(node.expression)), let text = ruleText(for: node, context: context) else { return }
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

    private struct Config {
        let helperFile: String
        let helperFunctions: [String]
        let allowedExtensions: [AllowedDateExtension]
        let text: RuleText
    }

    private static func rule(in context: TraversalContext) -> Config? {
        for rule in context.rules {
            guard case let .forbidFoundationMonthMath(helperFile, helperFunctions, allowedExtensions, text) = rule else {
                continue
            }
            return Config(
                helperFile: helperFile, helperFunctions: helperFunctions, allowedExtensions: allowedExtensions, text: text
            )
        }
        return nil
    }

    private static func ruleText(for node: some SyntaxProtocol, context: TraversalContext) -> RuleText? {
        guard let rule = rule(in: context) else { return nil }
        if context.relativePath == rule.helperFile, let function = enclosingFunction(of: node),
           rule.helperFunctions.contains(function) { return nil }
        return rule.text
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
            if let ext = parent.as(ExtensionDeclSyntax.self) { return normalizedType(ext.extendedType) }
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
        return componentsCallees.contains(normalizedType(call.calledExpression)) ? call : nil
    }

    private static func isAddableUnit(_ value: ExprSyntax) -> Bool {
        if let member = value.as(MemberAccessExprSyntax.self) {
            let base = member.base.map { normalizedType($0) }
            return addableUnits.contains(unescaped(member.declName.baseName.text))
                && (base.map(unitBases.contains) ?? true)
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
        if namesMonthMember(expression) { return [expression] }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           subscriptCall.arguments.contains(where: { argument in
               argument.label?.text == "keyPath" && namesMonthField(argument.expression)
           }) {
            return [ExprSyntax(subscriptCall)]
        }
        return []
    }

    /// k.month, or a bare month inside an extension of DateComponents or NSDateComponents, where it is self.month.
    private static func namesMonthMember(_ expression: ExprSyntax) -> Bool {
        if let member = expression.as(MemberAccessExprSyntax.self), member.base != nil {
            return monthFields.contains(unescaped(member.declName.baseName.text))
        }
        guard let reference = expression.as(DeclReferenceExprSyntax.self),
              monthFields.contains(unescaped(reference.baseName.text)),
              let extended = enclosingExtension(of: reference) else { return false }
        return componentsTypes.contains(extended)
    }

    private static func isDateType(_ type: String) -> Bool {
        dateTypes.contains(type) || dateTypes.contains { type.hasPrefix($0 + ".") }
    }

    /// The names a member declaration adds; a declaration with no name (an #if block, say) counts under its kind.
    private static func memberNames(_ decl: DeclSyntax) -> [String] {
        if let function = decl.as(FunctionDeclSyntax.self) { return [unescaped(function.name.text)] }
        if let variable = decl.as(VariableDeclSyntax.self) {
            return variable.bindings.map { unescaped($0.pattern.trimmedDescription) }
        }
        if decl.is(InitializerDeclSyntax.self) { return ["init"] }
        if decl.is(SubscriptDeclSyntax.self) { return ["subscript"] }
        if let named = decl.asProtocol(NamedDeclSyntax.self) { return [unescaped(named.name.text)] }
        return ["\(decl.kind)"]
    }

    /// One spelling per type: drops a leading Foundation. or Swift., one pair of parentheses around one type, a
    /// trailing ? or !, and Optional<X>, until nothing changes. (Foundation.Date)? and Optional<Date> are Date.
    /// The node's tokens without trivia (comments, spaces) or backticks, normalized.
    /// An attributed type (inout, borrowing, consuming, __shared, __owned, sending, @attributes) is its base type.
    static func normalizedType(_ node: some SyntaxProtocol) -> String {
        if let attributed = Syntax(node).as(AttributedTypeSyntax.self) { return normalizedType(attributed.baseType) }
        return normalizedType(node.tokens(viewMode: .sourceAccurate).map { unescaped($0.text) }.joined())
    }

    static func normalizedType(_ text: String) -> String {
        var type = text.filter { !$0.isWhitespace }
        while true {
            let before = type
            for prefix in ["Foundation.", "Swift."] where type.hasPrefix(prefix) { type.removeFirst(prefix.count) }
            if type.hasSuffix("?") || type.hasSuffix("!") { type.removeLast() }
            if type.hasPrefix("Optional<"), type.hasSuffix(">") {
                type = String(type.dropFirst("Optional<".count).dropLast())
            }
            if isOneParenthesizedType(type) { type = String(type.dropFirst().dropLast()) }
            if type == before { return type }
        }
    }

    /// "(X)" where the first parenthesis closes at the end and holds no top-level comma (a tuple).
    private static func isOneParenthesizedType(_ type: String) -> Bool {
        guard type.hasPrefix("("), type.hasSuffix(")") else { return false }
        var depth = 0
        for (offset, character) in type.enumerated() {
            if "(<[".contains(character) { depth += 1 }
            if ")>]".contains(character) { depth -= 1 }
            if depth == 0, offset < type.count - 1 { return false }
            if depth == 1, character == "," { return false }
        }
        return true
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
