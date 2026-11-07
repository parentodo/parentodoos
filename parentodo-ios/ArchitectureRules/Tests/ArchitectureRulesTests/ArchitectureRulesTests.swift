import Foundation
import XCTest
@testable import architecture_check

final class ArchitectureRulesTests: XCTestCase {
    func testInlineTransactionClosureIsRejected() throws {
        let violations = try check(
            "Repositories",
            """
            final class TodoRepository {
                func persistFailure() {
                    db.runTransaction({ transaction, errorPointer in
                        transaction.updateData([:], forDocument: operationRef)
                        return nil
                    })
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION" }.count, 1)
    }

    func testNamedClosureReferenceIsRejected() throws {
        let violations = try check(
            "Repositories",
            """
            final class TodoRepository {
                func persistFailure() {
                    let block = { transaction, errorPointer in
                        return nil
                    }
                    db.runTransaction(block)
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION" }.count, 1)
    }

    func testSelfFactoryCallIsAccepted() throws {
        let violations = try check(
            "Repositories",
            """
            final class TodoRepository {
                func persistFailure() {
                    db.runTransaction(Self.makeBlock(operationRef))
                }

                nonisolated static func makeBlock(_ ref: String) -> (Any, Any) -> Any? {
                    { [ref] _, _ in nil }
                }
            }
            """
        )

        XCTAssertFalse(violations.contains { $0.ruleID == "REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION" })
    }

    func testNonRepositoryFileNameIsAccepted() throws {
        let violations = try check(
            "Repositories",
            """
            struct TodoMutationTimestamp {
                let value: Date
            }
            """
        )

        XCTAssertFalse(violations.contains { $0.ruleID == "REPOSITORY_NAMING" })
    }

    func testViewModelFileSuffixIsStillEnforced() throws {
        let violations = try check(
            "ViewModels",
            """
            @Observable
            final class HomeViewModel {
                var title = ""
            }
            """,
            fileName: "Home.swift"
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "VIEWMODEL_NAMING" })
    }

    func testViewModelMustUseObservable() throws {
        let violations = try check(
            "ViewModels",
            """
            final class HomeViewModel {
                var title = ""
            }
            """
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "VIEWMODEL_MUST_USE_OBSERVABLE" })
    }

    func testClassBasedViewIsRejected() throws {
        let violations = try check(
            "Views",
            """
            class HomeView: View {
                var body: some View { EmptyView() }
            }
            """
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "VIEW_MUST_BE_STRUCT" })
    }

    func testRepositoryDowncastIsRejectedInViews() throws {
        let violations = try check(
            "Views",
            """
            struct HomeView: View {
                var body: some View {
                    if let concrete = repo as? TodoRepository {
                        Text(concrete.name)
                    }
                }
            }
            """
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "VIEW_NO_REPOSITORY_DOWNCAST" })
    }

    func testRepositoryInstantiationIsRejectedInViews() throws {
        let violations = try check(
            "Views",
            """
            struct HomeView: View {
                let repository = TodoRepository()
                var body: some View { EmptyView() }
            }
            """
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "VIEW_NO_REPOSITORY_INSTANTIATION" })
    }

    func testStoreMustNotImportFirebase() throws {
        let violations = try check(
            "Store",
            """
            import Foundation
            import FirebaseFirestore

            @Observable
            final class FamilyDataStore {}
            """,
            fileName: "FamilyDataStore.swift"
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "STORE_NO_FIREBASE" })
    }

    func testSwiftLintSuppressionIsRejected() throws {
        let violations = try check(
            "Views",
            """
            // swiftlint:disable force_unwrapping
            struct HomeView: View {
                var body: some View { EmptyView() }
            }
            """
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "SOURCE_NO_SWIFTLINT_SUPPRESSION" })
    }

    func testAppSourcesPassEveryRule() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Parentodo/Sources", isDirectory: true)

        let violations = ArchitectureChecker(sourcesDir: sources.path).run()

        XCTAssertTrue(
            violations.isEmpty,
            violations.map { "\($0.file):\($0.line) [\($0.ruleID)] \($0.message)" }.joined(separator: "\n")
        )
    }

    func testTrailingTransactionClosureIsRejected() throws {
        let violations = try check(
            "Repositories",
            """
            final class TodoRepository {
                func persistFailure() {
                    db.runTransaction { transaction, errorPointer in
                        return nil
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION" }.count, 1)
    }

    func testForcedRepositoryDowncastIsRejected() throws {
        let violations = try check(
            "Models",
            """
            struct Box {
                func f(_ value: Any) -> Any {
                    value as! TodoRepository
                }
            }
            """
        )

        XCTAssertTrue(violations.contains { $0.ruleID == "MODEL_NO_REPOSITORY_DOWNCAST" })
    }

    func testSwiftLintDirectiveInStringLiteralIsAccepted() throws {
        let violations = try check(
            "Views",
            """
            struct HomeView: View {
                var body: some View {
                    Text("swiftlint:disable force_unwrapping")
                }
            }
            """
        )

        XCTAssertFalse(violations.contains { $0.ruleID == "SOURCE_NO_SWIFTLINT_SUPPRESSION" })
    }

    func testUnreadableSourceReportsReadFailure() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let views = root.appendingPathComponent("Views", isDirectory: true)
        try FileManager.default.createDirectory(
            at: views.appendingPathComponent("Broken.swift", isDirectory: true),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        let violations = ArchitectureChecker(sourcesDir: root.path).run()

        XCTAssertTrue(violations.contains { $0.ruleID == "SOURCE_READ_FAILURE" })
    }

    func testIntentFunctionMustNotChangeVisibleState() throws {
        let violations = try check(
            "Views",
            """
            struct RowView: View {
                @State var todos: [String] = []
                func requestArchiveConfirmation() {
                    todos = []
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_INTENT_IS_PURE" }.count, 1)
    }

    func testIntentFunctionMaySetPendingAndPresentedFlags() throws {
        let violations = try check(
            "Views",
            """
            struct RowView: View {
                @State var pendingArchive = false
                @State var isPresented = false
                func requestArchiveConfirmation() {
                    pendingArchive = true
                    isPresented = true
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_INTENT_IS_PURE" }.count, 0)
    }

    func testTapGestureOverControlsIsRejected() throws {
        let violations = try check(
            "Views",
            """
            struct ListView: View {
                var body: some View {
                    ScrollView {
                        Button("Archive") {}
                    }
                    .onTapGesture {}
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_TAP_GESTURE_OVER_CONTROLS" }.count, 1)
    }

    func testTapGestureOnPlainRowIsAccepted() throws {
        let violations = try check(
            "Views",
            """
            struct RowView: View {
                var body: some View {
                    Text("Todo")
                        .onTapGesture {}
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_TAP_GESTURE_OVER_CONTROLS" }.count, 0)
    }

    func testConfirmationClosureWithSideEffectIsRejected() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") {
                        onCollapse()
                        model.requestArchiveConfirmation(for: todo)
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_CONFIRM_REQUEST_IS_ISOLATED" }.count, 1)
    }

    func testConfirmationClosureAloneIsAccepted() throws {
        let violations = try check(
            "Views",
            """
            struct Row: View {
                var body: some View {
                    Button("Archive") {
                        model.requestArchiveConfirmation(for: todo)
                    }
                }
            }
            """
        )

        XCTAssertEqual(violations.filter { $0.ruleID == "VIEW_CONFIRM_REQUEST_IS_ISOLATED" }.count, 0)
    }

    private func check(
        _ layer: String,
        _ source: String,
        fileName: String? = nil
    ) throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let directory = root.appendingPathComponent(layer, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let name = fileName ?? defaultFileName(layer: layer, source: source)
        let file = directory.appendingPathComponent(name)
        try source.write(to: file, atomically: true, encoding: .utf8)

        return ArchitectureChecker(sourcesDir: root.path).run()
    }

    private func defaultFileName(layer: String, source: String) -> String {
        guard let range = source.range(of: "final class ") else { return "Fixture.swift" }
        let rest = source[range.upperBound...]
        let name = rest.prefix { $0.isLetter || $0.isNumber }
        return name.isEmpty ? "Fixture.swift" : "\(name).swift"
    }
}
