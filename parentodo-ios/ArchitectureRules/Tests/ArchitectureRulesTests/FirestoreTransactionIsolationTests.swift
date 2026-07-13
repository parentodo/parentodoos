import Foundation
import XCTest
@testable import architecture_check

final class FirestoreTransactionIsolationTests: XCTestCase {
    private let inlineRuleID = "REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION"
    private let factoryRuleID = "REPOSITORY_FIRESTORE_TRANSACTION_FACTORY_CONTRACT"
    private let swiftLintRuleID = "SOURCE_NO_SWIFTLINT_SUPPRESSION"
    private let sourceReadRuleID = "SOURCE_READ_FAILURE"

    func testInlineTransactionClosureIsRejected() throws {
        let source = """
        @MainActor
        final class TodoRepository {
            func persistFailure() {
                db.runTransaction({ transaction, errorPointer in
                    transaction.updateData([:], forDocument: operationRef)
                    return nil
                }, completion: { _, _ in })
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertEqual(violations.filter { $0.ruleID == inlineRuleID }.count, 1)
        XCTAssertEqual(violations.first { $0.ruleID == inlineRuleID }?.line, 4)
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }

    func testTrailingTransactionClosureIsRejected() throws {
        let source = """
        final class TodoRepository {
            func persistFailure() {
                db.runTransaction { transaction, errorPointer in
                    transaction.updateData([:], forDocument: operationRef)
                    return nil
                }
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertEqual(violations.filter { $0.ruleID == inlineRuleID }.count, 1)
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }
    func testNamedLocalTransactionClosureReferenceIsRejected() throws {
        let source = """
        final class TodoRepository {
            func persistFailure() {
                let block = { transaction, errorPointer in
                    transaction.updateData([:], forDocument: operationRef)
                    return nil
                }
                db.runTransaction(block)
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertEqual(violations.filter { $0.ruleID == inlineRuleID }.count, 1)
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
        XCTAssertTrue(
            violations.contains {
                $0.ruleID == inlineRuleID
                    && $0.message.contains("named closure reference")
            }
        )
    }
    func testParenthesizedTransactionClosureReferenceIsRejected() throws {
        let source = """
        final class TodoRepository {
            func persistFailure() {
                let block = { transaction, errorPointer in
                    transaction.updateData([:], forDocument: operationRef)
                    return nil
                }
                db.runTransaction((block))
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertEqual(violations.filter { $0.ruleID == inlineRuleID }.count, 1)
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }

    func testMemberTransactionClosureReferenceIsRejected() throws {
        let source = """
        final class TodoRepository {
            func persistFailure() {
                db.runTransaction(holder.block)
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertEqual(violations.filter { $0.ruleID == inlineRuleID }.count, 1)
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }


    func testContinuationWrappedDirectSelfFactoryFixtureIsAccepted() throws {
        let source = """
        final class TodoRepository {
            func persistFailure() async throws {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    db.runTransaction(
                        Self.makeOperationFailureTransactionBlock(
                            operationRef: operationRef,
                            familyId: familyId,
                            mapping: mapping
                        ),
                        completion: { _, error in
                            if let error {
                                continuation.resume(throwing: error)
                            } else {
                                continuation.resume(returning: ())
                            }
                        }
                    )
                }
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertFalse(violations.contains { $0.ruleID == inlineRuleID })
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }

    func testApprovedGuideFactoryFixtureIsAccepted() throws {
        let violations = try checkRepository(
            guideFactoryFixture(captureList: "[operationRef, familyRef]")
        )

        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }
    func testMissingConfiguredFactoryIsRejected() throws {
        let violations = try checkRepository(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef]",
                includeFactory: false
            )
        )

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(
            violations.contains {
                $0.ruleID == factoryRuleID
                    && $0.message.contains("factory 'makeGuideOperationTransactionBlock' is missing")
            }
        )
    }
    func testWrongOwnerCannotSatisfyConfiguredFactoryOrCallsite() throws {
        let source = """
        \(repositoryTransactionContractSupport(
            excludingFactoryName: "makeGuideOperationTransactionBlock",
            excludingCallsiteName: "drainGuideCreate"
        ))
        final class GuideTransactionContractSupport {
            func drainGuideCreate(
                operationRef: DocumentReference,
                familyRef: DocumentReference
            ) {
                db.runTransaction(
                    Self.makeGuideOperationTransactionBlock(
                        operationRef: operationRef,
                        familyRef: familyRef
                    )
                )
            }

            nonisolated static func makeGuideOperationTransactionBlock(
                operationRef: DocumentReference,
                familyRef: DocumentReference
            ) -> (Transaction, NSErrorPointer) -> Any? {
                { [operationRef, familyRef] transaction, errorPointer in
                    return nil
                }
            }
        }
        """

        let violations = try checkRepository(source)
        let contractViolations = violations.filter { $0.ruleID == factoryRuleID }

        XCTAssertEqual(contractViolations.count, 2)
        XCTAssertTrue(contractViolations.contains {
            $0.message.contains("factory 'makeGuideOperationTransactionBlock' is missing for owner 'TodoRepository'")
        })
        XCTAssertTrue(contractViolations.contains {
            $0.message.contains("callsite 'drainGuideCreate' is missing for owner 'TodoRepository'")
        })
    }

    func testTopLevelFactoryCannotSatisfyConfiguredFactory() throws {
        let source = guideFactoryFixture(
            captureList: "[operationRef, familyRef]",
            includeFactory: false
        ) + """

        func makeGuideOperationTransactionBlock(
            operationRef: DocumentReference,
            familyRef: DocumentReference
        ) -> (Transaction, NSErrorPointer) -> Any? {
            { [operationRef, familyRef] transaction, errorPointer in
                return nil
            }
        }
        """

        let violations = try checkRepository(source)

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(violations.contains {
            $0.ruleID == factoryRuleID
                && $0.message.contains("factory 'makeGuideOperationTransactionBlock' is missing for owner 'TodoRepository'")
        })
    }

    func testNestedFactoryCannotSatisfyConfiguredFactory() throws {
        let source = guideFactoryFixture(
            captureList: "[operationRef, familyRef]",
            includeFactory: false
        ) + """

        extension TodoRepository {
            func enclosingFunction() {
                func makeGuideOperationTransactionBlock(
                    operationRef: DocumentReference,
                    familyRef: DocumentReference
                ) -> (Transaction, NSErrorPointer) -> Any? {
                    { [operationRef, familyRef] transaction, errorPointer in
                        return nil
                    }
                }
            }
        }
        """

        let violations = try checkRepository(source)

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(violations.contains {
            $0.ruleID == factoryRuleID
                && $0.message.contains("factory 'makeGuideOperationTransactionBlock' is missing for owner 'TodoRepository'")
        })
    }

    func testProtocolFactoryRequirementCannotSatisfyConfiguredFactory() throws {
        let source = guideFactoryFixture(
            captureList: "[operationRef, familyRef]",
            includeFactory: false
        ) + """

        protocol TodoRepository {
            static func makeGuideOperationTransactionBlock(
                operationRef: DocumentReference,
                familyRef: DocumentReference
            ) -> (Transaction, NSErrorPointer) -> Any?
        }
        """

        let violations = try checkRepository(source)

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(violations.contains {
            $0.ruleID == factoryRuleID
                && $0.message.contains("factory 'makeGuideOperationTransactionBlock' is missing for owner 'TodoRepository'")
        })
    }

    func testProtocolRequirementDoesNotSatisfyMissingConcreteCallsite() throws {
        let violations = try checkRepository(
            departParentFixture(
                callsiteBody: """
                db.runTransaction(
                    Self.makeDepartParentTransactionBlock(context: context)
                )
                """,
                concreteCallsiteName: "renamedDepartParent"
            )
        )

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(
            violations.contains {
                $0.ruleID == factoryRuleID
                    && $0.message.contains("callsite 'departParent' is missing")
            }
        )
    }

    func testDuplicateConfiguredFactoryIsRejectedAtTheDuplicateDeclaration() throws {
        let duplicateFactory = """
        extension TodoRepository {
            nonisolated static func makeGuideOperationTransactionBlock(
                operationRef: DocumentReference,
                familyRef: DocumentReference
            ) -> (Transaction, NSErrorPointer) -> Any? {
                { [operationRef, familyRef] transaction, errorPointer in
                    return nil
                }
            }
        }
        """
        let source = guideFactoryFixture(captureList: "[operationRef, familyRef]")
            + "\n\n"
            + duplicateFactory
            + "\n\n"
            + duplicateFactory
        let violations = try checkRepository(source)
        let contractViolations = violations.filter { $0.ruleID == factoryRuleID }
        let expected = sourceLocation(
            of: "nonisolated static func makeGuideOperationTransactionBlock(",
            occurrence: 2,
            in: source
        )

        XCTAssertEqual(contractViolations.count, 1)
        let violation = try XCTUnwrap(contractViolations.first)
        XCTAssertEqual(URL(fileURLWithPath: violation.file).lastPathComponent, "TodoRepository.swift")
        XCTAssertEqual(violation.line, expected.line)
        XCTAssertEqual(violation.column, expected.column)
        XCTAssertTrue(
            violation.message.contains(
                "factory 'makeGuideOperationTransactionBlock' must be declared exactly once"
            )
        )
        XCTAssertTrue(violation.message.contains("found 3 concrete declarations"))
    }

    func testDuplicateConfiguredCallsiteIsRejectedAtTheDuplicateDeclaration() throws {
        let duplicateCallsite = """
        extension FamilyRepository {
            func departParent(context: DepartParentContext) {
                db.runTransaction(
                    Self.makeDepartParentTransactionBlock(context: context)
                )
            }
        }
        """
        let source = departParentFixture(
            callsiteBody: """
            db.runTransaction(
                Self.makeDepartParentTransactionBlock(context: context)
            )
            """
        ) + "\n\n"
            + duplicateCallsite
            + "\n\n"
            + duplicateCallsite
        let violations = try checkRepository(source)
        let contractViolations = violations.filter { $0.ruleID == factoryRuleID }
        let expected = sourceLocation(
            of: "func departParent(context: DepartParentContext) {",
            occurrence: 2,
            in: source
        )

        XCTAssertEqual(contractViolations.count, 1)
        let violation = try XCTUnwrap(contractViolations.first)
        XCTAssertEqual(URL(fileURLWithPath: violation.file).lastPathComponent, "TodoRepository.swift")
        XCTAssertEqual(violation.line, expected.line)
        XCTAssertEqual(violation.column, expected.column)
        XCTAssertTrue(
            violation.message.contains(
                "callsite 'departParent' must be declared exactly once"
            )
        )
        XCTAssertTrue(violation.message.contains("found 3 concrete declarations"))
    }

    func testProtocolRequirementIsSkippedWhileConcreteCallsiteIsChecked() throws {
        let validFixture = departParentFixture(
            callsiteBody: """
            db.runTransaction(
                Self.makeDepartParentTransactionBlock(context: context)
            )
            """
        )
        let validViolations = try checkRepository(validFixture)
        XCTAssertFalse(validViolations.contains { $0.ruleID == factoryRuleID })

        let invalidViolations = try checkRepository(
            departParentFixture(callsiteBody: "recordDeparture(context)")
        )
        XCTAssertEqual(invalidViolations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(
            invalidViolations.contains {
                $0.ruleID == factoryRuleID
                    && $0.message.contains("must invoke runTransaction")
            }
        )
    }

    func testFactoryRequiresNonisolatedStaticAndExactReturnType() throws {
        let validFixture = guideFactoryFixture(captureList: "[operationRef, familyRef]")

        try assertFactoryContractViolation(
            validFixture.replacingOccurrences(of: "nonisolated static", with: "static")
        )
        try assertFactoryContractViolation(
            validFixture.replacingOccurrences(
                of: "(Transaction, NSErrorPointer) -> Any?",
                with: "Any?"
            )
        )
    }

    func testApprovedCallsiteRequiresTheCorrectSelfFactory() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "[operationRef, familyRef]")
                .replacingOccurrences(
                    of: "Self.makeGuideOperationTransactionBlock(",
                    with: "Self.makeOperationAcknowledgementTransactionBlock("
                )
        )
    }
    func testNamedFactoryBindingIsRejectedAtConfiguredCallsite() throws {
        let violations = try checkRepository(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef]",
                callsiteBody: """
                let block = Self.makeGuideOperationTransactionBlock(
                    operationRef: operationRef,
                    familyRef: familyRef
                )
                db.runTransaction(block)
                """
            )
        )

        XCTAssertEqual(violations.filter { $0.ruleID == inlineRuleID }.count, 1)
        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(violations.contains {
            $0.ruleID == factoryRuleID
                && $0.message.contains(
                    "first runTransaction argument must be exactly Self.makeGuideOperationTransactionBlock"
                )
        })
    }
    func testIdentityWrappedTransactionFactoryIsRejected() throws {
        try assertUnapprovedTransactionExpressionIsRejected("identity(block)")
    }

    func testImmediatelyInvokedTransactionFactoryWrapperIsRejected() throws {
        try assertUnapprovedTransactionExpressionIsRejected("""
        ({
            Self.makeGuideOperationTransactionBlock(
                operationRef: operationRef,
                familyRef: familyRef
            )
        }())
        """)
    }

    func testMemberTransactionFactoryIsRejected() throws {
        try assertUnapprovedTransactionExpressionIsRejected("holder.makeBlock()")
    }

    func testUnconfiguredSelfTransactionFactoryIsRejected() throws {
        try assertUnapprovedTransactionExpressionIsRejected(
            "Self.makeTransactionBlock(operationRef: operationRef)"
        )
    }

    func testConfiguredCallsiteCannotBeSatisfiedByUnusedClosure() throws {
        let violations = try checkRepository(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef]",
                callsiteBody: """
                let unusedTransaction = {
                    db.runTransaction(
                        Self.makeGuideOperationTransactionBlock(
                            operationRef: operationRef,
                            familyRef: familyRef
                        )
                    )
                }
                """
            )
        )

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(violations.contains {
            $0.ruleID == factoryRuleID
                && $0.message.contains("must invoke runTransaction")
        })
        XCTAssertFalse(violations.contains { $0.ruleID == inlineRuleID })
    }

    func testConfiguredCallsiteCannotBeSatisfiedByNeverCalledLocalFunction() throws {
        let violations = try checkRepository(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef]",
                callsiteBody: """
                func submitGuideOperation() {
                    db.runTransaction(
                        Self.makeGuideOperationTransactionBlock(
                            operationRef: operationRef,
                            familyRef: familyRef
                        )
                    )
                }
                """
            )
        )

        XCTAssertEqual(violations.filter { $0.ruleID == factoryRuleID }.count, 1)
        XCTAssertTrue(violations.contains {
            $0.ruleID == factoryRuleID
                && $0.message.contains("must invoke runTransaction")
        })
        XCTAssertFalse(violations.contains { $0.ruleID == inlineRuleID })
    }

    func testApprovedAppTransactionFactoriesSatisfyContract() {
        let sources = appSourcesDirectory()
        XCTAssertTrue(FileManager.default.fileExists(atPath: sources.path))

        let violations = ArchitectureChecker(sourcesDir: sources.path).run()

        XCTAssertFalse(
            violations.contains { $0.ruleID == factoryRuleID },
            violations
                .filter { $0.ruleID == factoryRuleID }
                .map(\.xcodeError)
                .joined(separator: "\n")
        )
        XCTAssertTrue(
            violations.isEmpty,
            violations.map(\.xcodeError).joined(separator: "\n")
        )
    }
    func testUnreadableRepositorySourceReportsItsReadFailureInsteadOfMissingContracts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let repositories = root.appendingPathComponent("Repositories", isDirectory: true)
        let unreadableFile = repositories.appendingPathComponent("Unreadable.swift")
        try FileManager.default.createDirectory(at: repositories, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(
            atPath: unreadableFile.path,
            withDestinationPath: "missing.swift"
        )

        let violations = ArchitectureChecker(sourcesDir: root.path).run()
        let readFailures = violations.filter { $0.ruleID == sourceReadRuleID }

        XCTAssertEqual(readFailures.count, 1)
        let violation = try XCTUnwrap(readFailures.first)
        XCTAssertEqual(violation.file, unreadableFile.path)
        XCTAssertEqual(violation.line, 1)
        XCTAssertEqual(violation.column, 1)
        XCTAssertTrue(violation.message.contains("Unable to read Swift source file"))
        XCTAssertTrue(violation.message.contains("NSCocoaErrorDomain"))
        XCTAssertFalse(violations.contains { $0.ruleID == factoryRuleID })
    }

    func testMissingTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "[operationRef]")
        )
    }

    func testExplicitTransactionCaptureListIsRequired() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "")
        )
    }

    func testExtraTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "[operationRef, familyRef, extra]")
        )
    }

    func testGlobalTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(
                prefix: "let familyRef: DocumentReference = globalReference",
                factoryParameters: "operationRef: DocumentReference",
                captureList: "[operationRef, familyRef]"
            )
        )
    }

    func testMemberTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef = holder.familyRef]"
            )
        )
    }

    func testCallTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef = makeFamilyReference()]"
            )
        )
    }

    func testSubscriptTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef = references[0]]"
            )
        )
    }

    func testSelfTransactionCaptureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "[operationRef, self]")
        )
    }

    func testWeakAndUnownedTransactionCapturesAreRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "[operationRef, weak familyRef]")
        )
        try assertFactoryContractViolation(
            guideFactoryFixture(captureList: "[operationRef, unowned familyRef]")
        )
    }

    func testExplicitSelfInsideTransactionClosureIsRejected() throws {
        try assertFactoryContractViolation(
            guideFactoryFixture(
                captureList: "[operationRef, familyRef]",
                closureBody: "self.recordTransaction()"
            )
        )
    }

    func testSwiftLintSuppressionCommentsAreRejectedAtCommentLocation() throws {
        let directives = [
            "swiftlint:disable file_length",
            "swiftlint:enable file_length",
            "swiftlint:disable:this file_length",
            "swiftlint:disable:next file_length",
        ]

        for directive in directives {
            let violations = try checkSources("// \(directive)\nlet value = 1\n")

            XCTAssertEqual(
                violations.filter { $0.ruleID == swiftLintRuleID }.count,
                1,
                directive
            )
            XCTAssertEqual(
                violations.first { $0.ruleID == swiftLintRuleID }?.line,
                1,
                directive
            )
        }
    }

    func testSwiftLintDirectiveTextInStringLiteralIsAccepted() throws {
        let violations = try checkSources(#"let directive = "swiftlint:disable file_length""#)

        XCTAssertFalse(violations.contains { $0.ruleID == swiftLintRuleID })
    }

    private func assertFactoryContractViolation(
        _ source: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let violations = try checkRepository(source)
        XCTAssertTrue(
            violations.contains { $0.ruleID == factoryRuleID },
            file: file,
            line: line
        )
    }
    private func assertUnapprovedTransactionExpressionIsRejected(
        _ expression: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let source = """
        final class TodoRepository {
            func persistFailure() {
                db.runTransaction(
                    \(expression)
                )
            }
        }
        """

        let violations = try checkRepository(
            source,
            includingTransactionContractBaseline: true
        )

        XCTAssertEqual(
            violations.filter { $0.ruleID == inlineRuleID }.count,
            1,
            file: file,
            line: line
        )
        XCTAssertFalse(
            violations.contains { $0.ruleID == factoryRuleID },
            file: file,
            line: line
        )
    }

    private func guideFactoryFixture(
        prefix: String = "",
        factoryParameters: String = "operationRef: DocumentReference, familyRef: DocumentReference",
        captureList: String,
        closureBody: String = "return nil",
        includeFactory: Bool = true,
        callsiteBody: String? = nil
    ) -> String {
        let factory = includeFactory
            ? """
            nonisolated static func makeGuideOperationTransactionBlock(
                \(factoryParameters)
            ) -> (Transaction, NSErrorPointer) -> Any? {
                { \(captureList) transaction, errorPointer in
                    \(closureBody)
                }
            }
            """
            : ""
        let callsite = callsiteBody ?? """
        db.runTransaction(
            Self.makeGuideOperationTransactionBlock(
                operationRef: operationRef,
                familyRef: familyRef
            )
        )
        """

        return """
        \(prefix)
        \(repositoryTransactionContractSupport(
            excludingFactoryName: "makeGuideOperationTransactionBlock",
            excludingCallsiteName: "drainGuideCreate"
        ))
        final class TodoRepository {
            func drainGuideCreate(
                operationRef: DocumentReference,
                familyRef: DocumentReference
            ) {
                \(callsite)
            }

            \(factory)
        }
        """
    }

    private func departParentFixture(
        callsiteBody: String,
        concreteCallsiteName: String = "departParent"
    ) -> String {
        """
        \(repositoryTransactionContractSupport(
            excludingFactoryName: "makeDepartParentTransactionBlock",
            excludingCallsiteName: "departParent"
        ))
        protocol FamilyRepositoryProtocol {
            func departParent(context: DepartParentContext)
        }

        final class FamilyRepository: FamilyRepositoryProtocol {
            func \(concreteCallsiteName)(context: DepartParentContext) {
                \(callsiteBody)
            }

            nonisolated static func makeDepartParentTransactionBlock(
                context: DepartParentContext
            ) -> (Transaction, NSErrorPointer) -> Any? {
                { [context] transaction, errorPointer in
                    return nil
                }
            }
        }
        """
    }

    private func repositoryTransactionContractSupport(
        excludingFactoryName: String,
        excludingCallsiteName: String
    ) -> String {
        var fixtures: [String] = []

        if excludingFactoryName != "makeDepartParentTransactionBlock",
           excludingCallsiteName != "departParent" {
            fixtures.append("""
            extension FamilyRepository {
                func departParent(context: DepartParentContext) {
                    db.runTransaction(
                        Self.makeDepartParentTransactionBlock(context: context)
                    )
                }

                nonisolated static func makeDepartParentTransactionBlock(
                    context: DepartParentContext
                ) -> (Transaction, NSErrorPointer) -> Any? {
                    { [context] transaction, errorPointer in
                        return nil
                    }
                }
            }
            """)
        }

        if excludingFactoryName != "makeOperationFailureTransactionBlock",
           excludingCallsiteName != "persistOperationFailure" {
            fixtures.append("""
            extension TodoRepository {
                func persistOperationFailure(
                    operationRef: DocumentReference,
                    familyId: String,
                    mapping: TodoMutationTerminalMapping
                ) {
                    db.runTransaction(
                        Self.makeOperationFailureTransactionBlock(
                            operationRef: operationRef,
                            familyId: familyId,
                            mapping: mapping
                        )
                    )
                }

                nonisolated static func makeOperationFailureTransactionBlock(
                    operationRef: DocumentReference,
                    familyId: String,
                    mapping: TodoMutationTerminalMapping
                ) -> (Transaction, NSErrorPointer) -> Any? {
                    { [operationRef, familyId, mapping] transaction, errorPointer in
                        return nil
                    }
                }
            }
            """)
        }

        if excludingFactoryName != "makeGuideOperationTransactionBlock",
           excludingCallsiteName != "drainGuideCreate" {
            fixtures.append("""
            extension TodoRepository {
                func drainGuideCreate(
                    operationRef: DocumentReference,
                    familyRef: DocumentReference
                ) {
                    db.runTransaction(
                        Self.makeGuideOperationTransactionBlock(
                            operationRef: operationRef,
                            familyRef: familyRef
                        )
                    )
                }

                nonisolated static func makeGuideOperationTransactionBlock(
                    operationRef: DocumentReference,
                    familyRef: DocumentReference
                ) -> (Transaction, NSErrorPointer) -> Any? {
                    { [operationRef, familyRef] transaction, errorPointer in
                        return nil
                    }
                }
            }
            """)
        }

        if excludingFactoryName != "makeOperationAcknowledgementTransactionBlock",
           excludingCallsiteName != "drainServerOperation" {
            fixtures.append("""
            extension TodoRepository {
                func drainServerOperation(
                    operationRef: DocumentReference,
                    familyId: String
                ) {
                    db.runTransaction(
                        Self.makeOperationAcknowledgementTransactionBlock(
                            operationRef: operationRef,
                            familyId: familyId
                        )
                    )
                }

                nonisolated static func makeOperationAcknowledgementTransactionBlock(
                    operationRef: DocumentReference,
                    familyId: String
                ) -> (Transaction, NSErrorPointer) -> Any? {
                    { [operationRef, familyId] transaction, errorPointer in
                        return nil
                    }
                }
            }
            """)
        }

        return fixtures.joined(separator: "\n\n")
    }
    private func appSourcesDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources", isDirectory: true)
    }
    private func sourceLocation(
        of needle: String,
        occurrence: Int,
        in source: String
    ) -> (line: Int, column: Int) {
        var searchStart = source.startIndex

        for index in 1...occurrence {
            guard let range = source.range(of: needle, range: searchStart..<source.endIndex) else {
                fatalError("Missing expected fixture text: \(needle)")
            }
            if index == occurrence {
                let prefix = source[..<range.lowerBound]
                let line = prefix.reduce(into: 1) { count, character in
                    if character == "\n" {
                        count += 1
                    }
                }
                let lineStart = prefix.lastIndex(of: "\n").map { source.index(after: $0) } ?? source.startIndex
                let column = source.distance(from: lineStart, to: range.lowerBound) + 1
                return (line, column)
            }
            searchStart = range.upperBound
        }

        fatalError("Invalid fixture occurrence: \(occurrence)")
    }

    private func checkRepository(
        _ source: String,
        includingTransactionContractBaseline: Bool = false
    ) throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let repositories = root.appendingPathComponent("Repositories", isDirectory: true)
        try FileManager.default.createDirectory(at: repositories, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceToCheck: String
        if includingTransactionContractBaseline {
            sourceToCheck = source + "\n\n" + repositoryTransactionContractSupport(
                excludingFactoryName: "",
                excludingCallsiteName: ""
            )
        } else {
            sourceToCheck = source
        }

        let file = repositories.appendingPathComponent("TodoRepository.swift")
        try sourceToCheck.write(to: file, atomically: true, encoding: .utf8)

        return ArchitectureChecker(sourcesDir: root.path).run()
    }

    private func checkSources(_ source: String) throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let app = root.appendingPathComponent("App", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file = app.appendingPathComponent("Fixture.swift")
        try source.write(to: file, atomically: true, encoding: .utf8)

        return ArchitectureChecker(sourcesDir: root.path).run()
    }
}
