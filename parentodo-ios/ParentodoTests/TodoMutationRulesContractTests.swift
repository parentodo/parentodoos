import Foundation
import Testing
@testable import Parentodo

/// Pins the Swift closed sets against the hand-copied lists in `firestore.rules`.
///
/// The operation types and error codes are duplicated by hand: Swift enums feed the client,
/// the rules file feeds Firestore. A divergence changes behavior only at runtime (a write that
/// the client queues is rejected by the server, or an error code the client retries is rejected
/// by the rules), so the contract is asserted structurally against the rules text itself.
@Suite("Todo mutation rules contract")
struct TodoMutationRulesContractTests {

    @Test("TodoMutationKind raw values equal the operation type allow-list in firestore.rules")
    func operationTypesMatchRulesAllowList() throws {
        let rules = try Self.rulesDocument()
        let swiftKinds = Set(TodoMutationKind.allCases.map(\.rawValue))
        let ruleKinds = try rules.quotedList(
            inFunction: "validOperationBase",
            anchor: "data.type in",
            list: "operation type allow-list"
        )

        #expect(
            swiftKinds == ruleKinds,
            Self.divergenceMessage(
                list: "operation type allow-list",
                rule: "validOperationBase",
                rulesPath: rules.displayPath,
                swift: swiftKinds,
                rules: ruleKinds,
                hint: "TodoMutationKind and the firestore.rules allow-list must change together."
            )
        )
    }

    @Test("Retryable TodoMutationErrorCode raw values equal the firestore.rules retry list")
    func retryableCodesMatchRulesRetryList() throws {
        let rules = try Self.rulesDocument()
        let swiftRetryable = Set(TodoMutationErrorCode.allCases.filter(\.isRetryable).map(\.rawValue))
        let ruleRetryable = try rules.quotedList(
            inFunction: "validQueuedOperationRetry",
            anchor: "last_error_code in",
            list: "last_error_code retry allow-list"
        )

        #expect(
            swiftRetryable == ruleRetryable,
            Self.divergenceMessage(
                list: "last_error_code retry allow-list",
                rule: "validQueuedOperationRetry",
                rulesPath: rules.displayPath,
                swift: swiftRetryable,
                rules: ruleRetryable,
                hint: "TodoMutationErrorCode.isRetryable and validQueuedOperationRetry must change together."
            )
        )
    }

    @Test("Terminal TodoMutationErrorCode raw values equal the firestore.rules rejection list")
    func terminalCodesMatchRulesRejectionList() throws {
        let rules = try Self.rulesDocument()
        let swiftTerminal = Set(TodoMutationErrorCode.allCases.filter { !$0.isRetryable }.map(\.rawValue))
        let ruleTerminal = try rules.quotedList(
            inFunction: "validOperationRejection",
            anchor: "last_error_code in",
            list: "last_error_code rejection allow-list"
        )

        #expect(
            swiftTerminal == ruleTerminal,
            Self.divergenceMessage(
                list: "last_error_code rejection allow-list",
                rule: "validOperationRejection",
                rulesPath: rules.displayPath,
                swift: swiftTerminal,
                rules: ruleTerminal,
                hint: "TodoMutationErrorCode.isRetryable and validOperationRejection must change together."
            )
        )
    }

    // MARK: - Rules lookup

    /// Walks up from this test file to the worktree's `parentodo-ios/firestore.rules`, so the
    /// contract test follows the checkout it was built from instead of an absolute path.
    @Test("OQ2: both Todo create builders write created_by_member_id = the actor, and only keys their create rule allows")
    func todoCreateBuildersMatchRulesKeyLists() throws {
        let rules = try Self.rulesDocument()
        let guide = TodoRepository.guideTodoDocumentData(
            TodoGuideTodoCreate(
                id: "guide-1__child-1__item-0", title: "Guide Todo", guideId: "guide-1", sourceGuideId: "guide-1",
                sourceGuideItemId: "item-0", subscriptionId: "guide-1__child-1", guideVersion: 1, subjectMemberId: "child-1",
                anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
                scheduleRule: ScheduleRule(distance: DateComponents(day: 1)), sortOrder: 0,
                windowStart: "2030-01-01", windowEnd: "2030-01-07", precision: .day, taskType: nil
            ),
            actorMemberId: "parent-1",
            guideVersion: 1
        )
        let custom = TodoRepository.customTodoDocumentData(
            CustomTodoDocumentPlan(
                todoId: "custom-0", title: "Custom", subjectKind: .family, subjectMemberId: nil,
                windowStart: "2030-01-01", windowEnd: "2030-01-01", precision: .day, dueAt: nil
            ),
            actorMemberId: "parent-1"
        )
        let guideAllowed = try rules.quotedList(inFunction: "validGuideTodoFields", anchor: "data.keys().hasOnly(", list: "Guide Todo key list")
        let customAllowed = try rules.quotedList(inFunction: "validCustomTodoFields", anchor: "data.keys().hasOnly(", list: "custom Todo key list")

        #expect(guide["created_by_member_id"] as? String == "parent-1")
        #expect(custom["created_by_member_id"] as? String == "parent-1")
        #expect(Set(guide.keys).subtracting(guideAllowed).isEmpty,
                "keys the Guide builder writes but validGuideTodoFields refuses: \(Set(guide.keys).subtracting(guideAllowed).sorted())")
        #expect(Set(custom.keys).subtracting(customAllowed).isEmpty,
                "keys the custom builder writes but validCustomTodoFields refuses: \(Set(custom.keys).subtracting(customAllowed).sorted())")
    }

    private static func rulesDocument(testFile: String = #filePath) throws -> TodoMutationRulesDocument {
        var directory = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        var searched: [String] = []
        for _ in 0..<6 {
            let candidate = directory.appendingPathComponent("firestore.rules")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let text = try String(contentsOf: candidate, encoding: .utf8)
                return TodoMutationRulesDocument(text: text, displayPath: candidate.path)
            }
            searched.append(candidate.path)
            directory = directory.deletingLastPathComponent()
            if directory.path == "/" { break }
        }
        throw TodoMutationRulesDocument.ParseError(
            "Could not find firestore.rules from #filePath \(testFile). Searched: \(searched.joined(separator: ", "))"
        )
    }

    private static func divergenceMessage(
        list: String,
        rule: String,
        rulesPath: String,
        swift: Set<String>,
        rules: Set<String>,
        hint: String
    ) -> Comment {
        let onlySwift = swift.subtracting(rules).sorted()
        let onlyRules = rules.subtracting(swift).sorted()
        return Comment(rawValue: """
        \(rulesPath): \(rule) '\(list)' diverged from the Swift closed set.
        Only in Swift: \(onlySwift)
        Only in rules: \(onlyRules)
        \(hint)
        """)
    }
}

// MARK: - Rules text extraction

/// Minimal reader for the literal string lists inside a rules function.
///
/// It deliberately avoids line numbers: the function is located by name and the list by the
/// expression that introduces it, so unrelated edits above the list do not break the test.
private struct TodoMutationRulesDocument {
    let text: String
    let displayPath: String

    init(text: String, displayPath: String) {
        self.text = Self.strippingLineComments(text)
        self.displayPath = displayPath
    }

    /// Returns the set of single-quoted strings in the `[...]` list that follows `anchor`
    /// inside `function`.
    func quotedList(inFunction function: String, anchor: String, list label: String) throws -> Set<String> {
        let body = try functionBody(named: function)
        guard let anchorRange = body.range(of: anchor) else {
            throw ParseError(
                "\(displayPath): function '\(function)' has no '\(anchor)' expression for the \(label). "
                    + "Rename or restructure the rule and update TodoMutationRulesContractTests."
            )
        }
        guard let bracketStart = body[anchorRange.upperBound...].firstIndex(of: "[") else {
            throw ParseError(
                "\(displayPath): \(label) in '\(function)' is not a '[' list literal after '\(anchor)'."
            )
        }
        guard let bracketEnd = body[bracketStart...].firstIndex(of: "]") else {
            throw ParseError("\(displayPath): \(label) in '\(function)' has an unterminated '[' list.")
        }

        let values = try quotedStrings(in: body[body.index(after: bracketStart)..<bracketEnd], label: label, function: function)
        guard !values.isEmpty else {
            throw ParseError("\(displayPath): \(label) in '\(function)' is empty.")
        }
        return Set(values)
    }

    private func functionBody(named name: String) throws -> String {
        let marker = "function \(name)("
        guard let start = text.range(of: marker) else {
            throw ParseError(
                "\(displayPath): function '\(name)' was not found. Rename or restructure the rule "
                    + "and update TodoMutationRulesContractTests."
            )
        }
        let end = text.range(of: "\n    function ", range: start.upperBound..<text.endIndex)?.lowerBound
            ?? text.endIndex
        return String(text[start.lowerBound..<end])
    }

    private func quotedStrings(in slice: Substring, label: String, function: String) throws -> [String] {
        var values: [String] = []
        var index = slice.startIndex
        while index < slice.endIndex {
            guard slice[index] == "'" else {
                index = slice.index(after: index)
                continue
            }
            let contentStart = slice.index(after: index)
            guard let close = slice[contentStart...].firstIndex(of: "'") else {
                throw ParseError("\(displayPath): unterminated string literal in \(label) of '\(function)'.")
            }
            values.append(String(slice[contentStart..<close]))
            index = slice.index(after: close)
        }
        return values
    }

    /// Drops `//` comments while respecting single-quoted strings, so a commented-out list
    /// entry can never be mistaken for an active one.
    private static func strippingLineComments(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var inQuote = false
            var result = ""
            var index = line.startIndex
            while index < line.endIndex {
                let character = line[index]
                if character == "'" { inQuote.toggle() }
                if !inQuote, character == "/" {
                    let next = line.index(after: index)
                    if next < line.endIndex, line[next] == "/" { break }
                }
                result.append(character)
                index = line.index(after: index)
            }
            return result
        }.joined(separator: "\n")
    }

    struct ParseError: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) {
            self.description = description
        }
    }
}
